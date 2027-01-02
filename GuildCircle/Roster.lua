-- Roster: hangi gönderenin hangi bağlı guildin üyesi olduğu.
--
-- Kendi guildimizi oyundan biliriz (GetGuildRosterInfo). Diğer guildlerin üye adlarını onların yayıncısı
-- kanala gönderir. Her guildde yayıncı, o guildin çevrimiçi addon kullanıcılarından alfabetik ilkidir.
-- Mesajlar (PREFIX_SYNC üzerinden):
--   H|<etiket>|<p ya da boş>|<liste özeti>   merhaba: kanala bağlanınca; "p" = yayıncı olduğunu düşünüyor
--   Q|<etiket>|<bildiğim özet>              bu guildin listesini iste
--   R|<etiket>|<özet>|<ad1,ad2,...>          üye listesi (normalize adlar, sıralı)
--   D|<etiket>|<eski özet>|<yeni özet>|<+ad,-ad,...>   liste değişikliği (guilde giren/çıkan);
--                                                  eski özeti tutmayan alıcı tam listeyi ister
-- Listeler yalnız bellekte tutulur (SavedVariables'a yazılmaz).
local _, ns = ...

local pairs, ipairs, type = pairs, ipairs, type
local strmatch, strgmatch, strgsub, format = string.match, string.gmatch, string.gsub, string.format
local tconcat, tsort, wipe = table.concat, table.sort, wipe
local GetTime = GetTime
local C_Timer = C_Timer

local Roster = {}
ns.Roster = Roster

local ROSTER_DEBOUNCE = 3       -- GUILD_ROSTER_UPDATE sonrası bekleme
local BROADCAST_MIN_GAP = 30    -- aynı guildin listesini en sık bu kadar saniyede bir yayınla
local REQUEST_MIN_GAP = 30      -- aynı guild için en sık bu kadar saniyede bir liste iste
local SAME_ASK = 5             -- aynı kişinin bu kadar saniye içindeki ikinci isteği tekrar sayılır
local REASSERT_GAP = 10
local DIFF_MAX = 20             -- bundan çok değişiklik olursa tam liste gönderilir

-- Kendi guildimiz
local ownSet, ownOnline, ownSorted = {}, {}, {}
local ownLeader                 -- rütbe sırası 0 olan üye
local prevSet = {}              -- yeniden kurarken bir önceki liste (değişikliği bulmak için)
local ownCount, ownHash, ownLoaded = 0, nil, false

-- Diğer guildler: rosters[etiket] = { set = {ad=true}, hash = "...", count = n }
local rosters = {}
-- Kendi guildimizde addon kullandığını bildiğimiz çevrimiçi oyuncular
local addonUsers = {}
local lastRequest = {}

local lastBroadcastTime, lastBroadcastHash = -1000, nil
local broadcastWanted, broadcastTimer = false, false
local rosterTimer = false
local lastReassert = -1000
local helloSent = false

---------------------------------------------------------------------------
-- Sorgular
---------------------------------------------------------------------------

-- true üye | false üye değil | nil henüz bilinmiyor (liste gelmedi)
function Roster.IsMember(tag, key)
	if tag == ns.myTag then
		if key == ns.myKey then return true end
		if not ownLoaded then return nil end
		return ownSet[key] == true
	end
	local r = rosters[tag]
	if not r then return nil end
	return r.set[key] == true
end

function Roster.OwnLeader() return ownLoaded and ownLeader or nil end
function Roster.OwnCount() return ownCount end

-- Testler için: bir guildin listesini unut (eski listeyi tutmayan alıcı).
function Roster._Forget(tag) rosters[tag] = nil end

function Roster.KnownCount(tag)
	local r = rosters[tag]
	return r and r.count or nil
end

function Roster.Publisher()
	local best = ns.myKey
	for k in pairs(addonUsers) do
		if ownOnline[k] ~= false and (not best or k < best) then best = k end
	end
	return best
end

local function iAmPublisher()
	return ns.myKey ~= nil and Roster.Publisher() == ns.myKey
end

local function canSend()
	return ns.link and ns.myTag and ns.transport and ns.transport:IsReady()
end

---------------------------------------------------------------------------
-- Gönderimler
---------------------------------------------------------------------------

local function sendHello()
	if not canSend() then return end
	helloSent = true
	ns.SendBody(ns.PREFIX_SYNC, format("H|%s|%s|%s", ns.myTag, iAmPublisher() and "p" or "", ownHash or ""))
end

-- seenHash: bir merhabada duyulan özet. Yeni bir özet duyulunca bekleme süresi beklenmez (ilk isteğimiz,
-- o guildden henüz kimse kanalda yokken gitmiş olabilir).
local lastRequestHash = {}

local function requestRoster(tag, seenHash)
	if not canSend() then return end
	local now = GetTime()
	local fresh = seenHash ~= nil and seenHash ~= lastRequestHash[tag]
	if not fresh and now - (lastRequest[tag] or -1000) < REQUEST_MIN_GAP then return end
	lastRequest[tag] = now
	if seenHash then lastRequestHash[tag] = seenHash end
	local r = rosters[tag]
	ns.SendBody(ns.PREFIX_SYNC, format("Q|%s|%s", tag, r and r.hash or ""))
end

local function broadcastNow()
	broadcastTimer = false
	if not broadcastWanted or not canSend() or not ownLoaded or not iAmPublisher() then return end
	local now = GetTime()
	local wait = BROADCAST_MIN_GAP - (now - lastBroadcastTime)
	if wait > 0 then
		broadcastTimer = true
		C_Timer.After(wait, broadcastNow)
		return
	end
	broadcastWanted = false
	lastBroadcastTime = now
	lastBroadcastHash = ownHash
	ns.SendBody(ns.PREFIX_SYNC, format("R|%s|%s|%s", ns.myTag, ownHash, tconcat(ownSorted, ",", 1, ownCount)))
end

local function wantBroadcast()
	broadcastWanted = true
	if not broadcastTimer then broadcastNow() end
end

-- Guilde giren/çıkan oldu: bütün listeyi değil yalnız farkı gönder (prevSet -> ownSet).
local diffParts = {}
local function sendDiff(oldHash)
	if not canSend() or not oldHash then return wantBroadcast() end
	local n = 0
	for k in pairs(ownSet) do
		if not prevSet[k] then
			n = n + 1
			if n > DIFF_MAX then break end
			diffParts[n] = "+" .. k
		end
	end
	if n <= DIFF_MAX then
		for k in pairs(prevSet) do
			if not ownSet[k] then
				n = n + 1
				if n > DIFF_MAX then break end
				diffParts[n] = "-" .. k
			end
		end
	end
	local body = n <= DIFF_MAX and n > 0 and format("D|%s|%s|%s|%s", ns.myTag, oldHash, ownHash, tconcat(diffParts, ",", 1, n))
	wipe(diffParts)
	if not body then return wantBroadcast() end
	lastBroadcastHash = ownHash
	ns.SendBody(ns.PREFIX_SYNC, body)
end

---------------------------------------------------------------------------
-- Kendi guild listemiz
---------------------------------------------------------------------------

local function rebuildOwn()
	rosterTimer = false
	if not IsInGuild() then
		wipe(ownSet); wipe(ownOnline); ownCount, ownHash, ownLoaded = 0, nil, false
		return
	end
	local total = GetNumGuildMembers()
	if not total or total == 0 then return end
	ownSet, prevSet = prevSet, ownSet
	wipe(ownSet); wipe(ownOnline)
	local n = 0
	ownLeader = nil
	for i = 1, total do
		local name, _, rank, _, _, _, _, _, online = GetGuildRosterInfo(i)
		local key = name and ns.NormalizeName(name)
		if key and not ownSet[key] then
			ownSet[key] = true
			if rank == 0 then ownLeader = key end
			ownOnline[key] = online and true or false
			n = n + 1
			ownSorted[n] = key
		end
	end
	for i = n + 1, #ownSorted do ownSorted[i] = nil end
	tsort(ownSorted)
	ownCount = n
	local wasLoaded, oldHash = ownLoaded, ownHash
	ownHash = ns.Hash(tconcat(ownSorted, ","))
	ownLoaded = true

	local wasPublisher = ns.lastPublisher == ns.myKey
	for k in pairs(addonUsers) do
		if ownOnline[k] == false then addonUsers[k] = nil end
	end
	ns.lastPublisher = Roster.Publisher()

	if not wasLoaded then
		if ns.myTag then ns.ReplayPending(ns.myTag) end
		-- İlk listede özetimiz belli oldu: yayıncıysak diğer guildler öğrensin.
		if helloSent and iAmPublisher() then sendHello() end
	elseif oldHash ~= ownHash and iAmPublisher() then
		sendDiff(oldHash)
	elseif not wasPublisher and iAmPublisher() then
		-- Önceki yayıncı çevrimdışı oldu, görev bize geçti: duyur.
		sendHello()
	end
	ns.Signal("ROSTER_CHANGED", ns.myTag)
end

local function requestGuildRoster()
	if not IsInGuild() then return end
	if C_GuildInfo and C_GuildInfo.GuildRoster then
		C_GuildInfo.GuildRoster()
	elseif GuildRoster then
		GuildRoster()
	end
end

Roster.Request = requestGuildRoster

ns.On("GUILD_ROSTER_UPDATE", function()
	if rosterTimer then return end
	rosterTimer = true
	C_Timer.After(ROSTER_DEBOUNCE, rebuildOwn)
end)

-- "X has gone offline." sistem mesajı: addon kullanıcısı hemen düşsün (yayıncı devri için).
local offlinePattern
if type(ERR_FRIEND_OFFLINE_S) == "string" then
	offlinePattern = "^" .. strgsub(strgsub(ERR_FRIEND_OFFLINE_S, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"), "%%%%s", "(.+)") .. "$"
end

ns.On("CHAT_MSG_SYSTEM", function(msg)
	if not offlinePattern or type(msg) ~= "string" or ns.IsSecret(msg) then return end
	local who = strmatch(msg, offlinePattern)
	if not who then return end
	who = strgsub(who, "|H.-|h%[?(.-)%]?|h", "%1")
	local key = ns.NormalizeName(who)
	if key and addonUsers[key] then
		addonUsers[key] = nil
		ownOnline[key] = false
		local pub = Roster.Publisher()
		if pub ~= ns.lastPublisher then
			ns.lastPublisher = pub
			if pub == ns.myKey then sendHello() end
		end
	end
end)

---------------------------------------------------------------------------
-- Gelen mesajlar
---------------------------------------------------------------------------

ns.handlers.H = function(body, _, key)
	local tag, flag, hash = strmatch(body, "^H|([^|]*)|([^|]*)|([^|]*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or key == ns.myKey then return end
	if tag == ns.myTag then
		if Roster.IsMember(tag, key) == false then return end
		addonUsers[key] = true
		ns.Members.SawUser(tag, key)
		ownOnline[key] = true
		ns.lastPublisher = Roster.Publisher()
		-- Yanlışlıkla yayıncı olduğunu sanan yeni gelene asıl yayıncının biz olduğumuzu bildir.
		if flag == "p" and iAmPublisher() then
			local now = GetTime()
			if now - lastReassert >= REASSERT_GAP then
				lastReassert = now
				sendHello()
			end
		end
		return
	end
	ns.Members.SawUser(tag, key)
	if hash ~= "" then
		local r = rosters[tag]
		if not r or r.hash ~= hash then requestRoster(tag, hash) end
	end
end

-- Katılan kişi listeyi arka arkaya iki kez isteyebilir (önce kanala girince, sonra merhabamızı duyunca).
-- İlk isteğinden sonra yayın başladıysa ikincisi için bütün liste yeniden gönderilmez.
local askedAt = {}

ns.handlers.Q = function(body, _, key)
	local tag, hash = strmatch(body, "^Q|([^|]*)|([^|]*)$")
	if not tag or tag ~= ns.myTag or key == ns.myKey then return end
	local now, before = GetTime(), askedAt[key]
	askedAt[key] = now
	if before and now - before <= SAME_ASK and lastBroadcastTime >= before and lastBroadcastHash == ownHash then return end
	if ownLoaded and hash ~= ownHash and iAmPublisher() then wantBroadcast() end
end

ns.handlers.R = function(body, _, key)
	local tag, hash, names = strmatch(body, "^R|([^|]*)|([^|]*)|(.*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	local cur = rosters[tag]
	if cur and cur.hash == hash then return end
	if ns.Hash(names) ~= hash then return end
	local set, n = {}, 0
	for name in strgmatch(names, "[^,]+") do
		set[name] = true
		n = n + 1
	end
	-- Gönderen yayınladığı listede olmalı; liste zaten biliniyorsa eski listede de olmalı.
	if not set[key] then return end
	if cur and not cur.set[key] then return end
	rosters[tag] = { set = set, hash = hash, count = n }
	ns.Signal("ROSTER_CHANGED", tag)
	ns.ReplayPending(tag)
end

ns.handlers.D = function(body, _, key)
	local tag, oldHash, newHash, changes = strmatch(body, "^D|([^|]*)|([^|]*)|([^|]*)|(.*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	local cur = rosters[tag]
	if cur and cur.hash == newHash then return end
	-- Eski listeyi tutmuyorsak farkı uygulayamayız: tam listeyi iste.
	if not cur or cur.hash ~= oldHash then return requestRoster(tag, newHash) end
	if not cur.set[key] then return end
	local set = {}
	for k in pairs(cur.set) do set[k] = true end
	for sign, name in strgmatch(changes, "([%+%-])([^,]+)") do
		set[name] = sign == "+" or nil
	end
	if not set[key] then return end
	local sorted, n = {}, 0
	for k in pairs(set) do
		n = n + 1
		sorted[n] = k
	end
	tsort(sorted)
	if ns.Hash(tconcat(sorted, ",")) ~= newHash then return requestRoster(tag, newHash) end
	rosters[tag] = { set = set, hash = newHash, count = n }
	ns.Signal("ROSTER_CHANGED", tag)
	ns.ReplayPending(tag)
end

---------------------------------------------------------------------------
-- Bağlantı yaşam döngüsü
---------------------------------------------------------------------------

ns.Listen("LINK_CHANGED", function(link)
	wipe(askedAt)
	wipe(rosters); wipe(addonUsers); wipe(lastRequest); wipe(lastRequestHash)
	lastBroadcastTime, lastBroadcastHash, broadcastWanted = -1000, nil, false
	helloSent = false
	if link and link.isTest then
		local set, n = {}, 0
		for _, full in ipairs(ns.FakeMemberNames()) do
			set[ns.NormalizeName(full)] = true
			n = n + 1
		end
		rosters[ns.Link.TEST_TAG] = { set = set, hash = "test", count = n }
	end
end)

ns.Listen("TRANSPORT_READY", function()
	requestGuildRoster()
	if not ns.link or not ns.myTag then return end
	sendHello()
	for _, g in ipairs(ns.link.guilds) do
		if g.tag ~= ns.myTag and not rosters[g.tag] then requestRoster(g.tag) end
	end
end)

ns.Listen("MYTAG_CHANGED", function()
	if canSend() and not helloSent then sendHello() end
end)

ns.On("PLAYER_LOGIN", requestGuildRoster)
