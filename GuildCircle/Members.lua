-- Members: bağlı guildlerin üyeleri (Üyeler penceresi için): çevrimiçi olanlar, istenirse çevrimdışılar da.
--
-- Kendi guildimizi oyundan okuruz. Diğer guildlerinki yalnız biri pencereyi açıkken sorulur; o guildden tek
-- bir addon kullanıcısı cevaplar ve cevabı kanaldaki herkes saklar. Kimse bakmıyorsa hiç mesaj gitmez.
-- Mesajlar (PREFIX_SYNC; bu harfleri bilmeyen eski sürümler yok sayar):
--   W|<etiket,etiket,...>    bu guildlerde kim çevrimiçi?
--   A|<etiket>               ben cevaplıyorum (aynı guildden diğerleri susar)
--   O|<etiket>|<toplam üye>|<rütbe;rütbe;...>|<bölge;bölge;...>|<kayıt,kayıt,...>
--        kayıt = tam ad:seviye:sınıf no:rütbe no:bölge no   (rütbe ve bölge no listelerdeki sıra; 0 = yok)
-- Çevrimiçi listesi gelince bütün üyeler de arkada sorulur (kutu işaretli olmasa da: işaretlenince hazır
-- olsunlar). Liste uzun olduğu için saatte en çok bir kez istenir, parça parça
-- ve kuyruk boşaldıkça gönderilir; araya giren çevrimiçi listesi beklemez, isimler geldikçe görünür:
--   V|<etiket,...>           bu guildlerin bütün üyeleri kim?
--   B|<etiket>               ben cevaplıyorum
--   F|<etiket>|<parça>|<parça sayısı>|<rütbe;rütbe;...>|<kayıt,kayıt,...>
--        kayıt = tam ad + seviye (2 hane) + sınıf no (36 tabanında 1 hane) + rütbe no (36 tabanında 1 hane)
-- Addonu kimler kullanıyor (satırdaki küçük işaret): selamını ya da sohbet mesajını duyduğumuz herkes kaydedilir.
-- Duymadıklarımız için pencere açıkken arada bir bildiklerimiz söylenir, o guildden olanlar eksikleri tamamlar:
--   U|<etiket>|?|<ad,ad,...>  bunları biliyorum, eksik var mı?
--   U|<etiket>|+|<ad,ad,...>  bunlar da kullanıyor (listede olmayan, önce kendini söyler)
-- Üye ve officer notları paylaşılmaz.
--
-- Diğer guildlerden gelen son listeler geldikleri biçimde kaydedilir (ns.db.members); girişte hemen gösterilir,
-- pencere açıkken arkada yenilenir. Yalnız bağlı olunan sohbetin listeleri tutulur, sohbetten ayrılınca silinir.
local _, ns = ...

local pairs, ipairs, tonumber = pairs, ipairs, tonumber
local strmatch, strgmatch, strgsub, format = string.match, string.gmatch, string.gsub, string.format
local tconcat, wipe = table.concat, wipe
local GetTime, C_Timer, time = GetTime, C_Timer, time

local Members = {}
ns.Members = Members

local TICK = 5              -- pencere açıkken bakma aralığı
local REFRESH_AFTER = 60    -- bilgi bu kadar eskiyince yeniden sorulur
local ASK_GAP = 15          -- aynı guild için iki soru arası (başkasının sorusu da sayılır)
local EXPIRE_AFTER = 180    -- bundan eski bilgi gösterilmez
local NO_ANSWER_AFTER = 20  -- cevap gelmezse "bilgi alınamıyor"
local ANSWER_TIME = 60     -- "cevaplıyorum" duyulunca listenin gelmesi için tanınan süre (kalabalık guild uzun sürer)
local ANSWER_GAP = 30       -- bir guild en sık bu kadar saniyede bir cevaplar
local COLLECT_DELAY = 2     -- cevaptan önce oyundan taze liste gelsin
local OWN_REFRESH = 15
local MAX_ENTRIES = 1000

local ONLINE_TRUST = 900    -- kayıtlı listedekiler bu süreden sonra çevrimiçi sayılmaz, çevrimdışılarda görünür

local FULL_REFRESH = 3600   -- bütün üyeler listesi bu kadar eskiyince yeniden sorulur
local FULL_ASK_GAP = 40     -- son sorudan ya da son parçadan bu kadar sonra yeniden sorulabilir
local FULL_ANSWER_GAP = 120
local FULL_PART = 50        -- bir parçadaki üye sayısı
local FULL_QUEUE = 3        -- kuyrukta bundan az mesaj kalınca sıradaki parça gönderilir

local USER_KEEP = 30 * 86400    -- bu kadar süredir addonla görülmeyen kişi artık işaretlenmez
local USER_ASK_GAP = 1800
local USER_MAX = 400

local data = {}             -- [etiket] = { list = {...}, total = n, time = t }
local last = {}             -- [etiket] = { list = {...}, total = n, at = saat }: son bilinen çevrimiçi listesi
local lastAsk, askingSince = {}, {}
local lastAnswer, answerToken = -1000, nil
local answerVia, answerMark -- son cevabın gittiği taşıma ve kuyruktaki yeri
local full = {}             -- [etiket] = { members = {ad = üye}, time = tamamlanma zamanı, new/raw/last/from = gelmekte olan liste }
local lastFullAsk = {}
local lastFullAnswer, fullToken = -1000, nil
local fullVia               -- bütün üyeler listesi şu an bu taşımadan gönderiliyor
local wantFull = false
local watching = false
local lastUserAsk = {}
local userHeard             -- bekleyen "+" cevabımız varken: başkalarının söylediği adlar
local lastOwnRefresh = -1000

---------------------------------------------------------------------------
-- Kendi guildimiz
---------------------------------------------------------------------------

local classIDs
local function classID(file)
	if not file or ns.IsSecret(file) then return 0 end
	if not classIDs then
		classIDs = {}
		for i = 1, 20 do
			local ok, _, f = pcall(GetClassInfo, i)
			if ok and f and not classIDs[f] then classIDs[f] = i end
		end
	end
	return classIDs[file] or 0
end

local function clean(v)
	if type(v) ~= "string" or ns.IsSecret(v) then return "" end
	return (strgsub(v, "[|;%c]", ""))
end

local function number(v)
	return (type(v) == "number" and not ns.IsSecret(v)) and v or 0
end

local function readOwn(withOffline)
	if not IsInGuild() then return nil end
	local total = GetNumGuildMembers()
	if not total or total == 0 then return nil end
	local list, offline, ranks, maxRank = {}, {}, {}, 0
	for i = 1, total do
		local name, rank, rankIndex, level, _, zone, _, _, online, _, file = GetGuildRosterInfo(i)
		local key, fullName = ns.NormalizeName(name)
		if key then
			rank, rankIndex = clean(rank), number(rankIndex)
			ranks[rankIndex] = rank
			if rankIndex > maxRank then maxRank = rankIndex end
			if online or withOffline then
				local t = online and list or offline
				t[#t + 1] = { key = key, full = fullName, level = number(level), class = classID(file),
					rank = rank, rankIndex = rankIndex, zone = online and clean(zone) or "", tag = ns.myTag,
					offline = not online }
			end
		end
	end
	return { list = list, offline = offline, ranks = ranks, maxRank = maxRank, total = total, time = GetTime() }
end

local function updateOwn()
	if not ns.myTag then return end
	data[ns.myTag] = readOwn(wantFull)
	ns.Signal("MEMBERS_CHANGED", ns.myTag)
end

---------------------------------------------------------------------------
-- Cevaplama
---------------------------------------------------------------------------

local function canSend()
	return ns.link and ns.transport and ns.transport:IsReady()
end

-- Metinleri sıra numarasına çevirir; aynı rütbe/bölge bir kez gönderilir.
local function indexer()
	local names, index = {}, {}
	return names, function(v)
		if v == "" then return 0 end
		local n = index[v]
		if not n then
			n = #names + 1
			names[n], index[v] = v, n
		end
		return n
	end
end

-- Rütbeler rütbe sırasına göre numaralanır: alıcı sıralamayı numaradan yapar.
local function rankIndexer(own)
	local ranks, rankNo = indexer()
	for i = 0, own.maxRank do if own.ranks[i] then rankNo(own.ranks[i]) end end
	return ranks, rankNo
end

local function sendAnswer()
	local own = canSend() and ns.myTag and readOwn()
	if not own then return end
	local ranks, rankNo = rankIndexer(own)
	local zones, zoneNo = indexer()
	local parts = {}
	for i, m in ipairs(own.list) do
		if i > MAX_ENTRIES then break end
		parts[i] = format("%s:%d:%d:%d:%d", strgsub(m.full, "[|,:]", ""), m.level, m.class, rankNo(m.rank), zoneNo(m.zone))
	end
	ns.SendBody(ns.PREFIX_SYNC, format("O|%s|%d|%s|%s|%s", ns.myTag, own.total,
		tconcat(ranks, ";"), tconcat(zones, ";"), tconcat(parts, ",")))
	answerVia, answerMark = ns.transport, ns.transport:Mark(ns.PREFIX_SYNC)
end

-- Önceki cevap hâlâ kuyrukta mı: yavaş sunucuda aynı liste üst üste yığılmasın.
local function answering()
	return answerVia ~= nil and answerVia == ns.transport and not answerVia:Passed(ns.PREFIX_SYNC, answerMark)
end

local function claimAnswer(token)
	if answerToken ~= token or not canSend() or not ns.myTag then return end
	answerToken = nil
	lastAnswer = GetTime()
	ns.SendBody(ns.PREFIX_SYNC, "A|" .. ns.myTag)
	ns.Roster.Request()
	C_Timer.After(COLLECT_DELAY, sendAnswer)
end

ns.handlers.W = function(body, _, key)
	local tags = strmatch(body, "^W|([^|]*)$")
	if not tags or not ns.link or key == ns.myKey then return end
	local now = GetTime()
	for tag in strgmatch(tags, "[^,]+") do
		if tag == ns.myTag then
			if not answerToken and now - lastAnswer >= ANSWER_GAP and not answering() then
				local token = {}
				answerToken = token
				-- Yayıncı hemen cevaplar. O eski sürümdeyse ya da yoksa diğerlerinden ilk davranan.
				if ns.Roster.Publisher() == ns.myKey then
					claimAnswer(token)
				else
					C_Timer.After(1.5 + math.random() * 3, function() claimAnswer(token) end)
				end
			end
		elseif ns.link.byTag[tag] then
			lastAsk[tag] = now
		end
	end
end

ns.handlers.A = function(body, _, key)
	local tag = strmatch(body, "^A|([^|]*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or key == ns.myKey or ns.Roster.IsMember(tag, key) == false then return end
	local now = GetTime()
	if tag == ns.myTag then
		answerToken = nil
		lastAnswer = now
	else
		-- Liste yolda: bu sürede yeniden sorma, "bilgi alınamıyor" deme.
		lastAsk[tag] = now + ANSWER_TIME - ASK_GAP
		if askingSince[tag] then askingSince[tag] = now + ANSWER_TIME - NO_ANSWER_AFTER end
	end
end

---------------------------------------------------------------------------
-- Bütün üyeler (çevrimdışılar dahil)
---------------------------------------------------------------------------

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function digit(n)
	if n < 0 or n > 35 then n = 0 end
	return B36:sub(n + 1, n + 1)
end

local function sendFull()
	local own = canSend() and ns.myTag and readOwn(true)
	if not own then return end
	local ranks, rankNo = rankIndexer(own)
	local rankText = tconcat(ranks, ";")
	local all = own.list
	for _, m in ipairs(own.offline) do all[#all + 1] = m end
	table.sort(all, function(a, b) return a.key < b.key end)
	local parts, transport = math.ceil(#all / FULL_PART), ns.transport
	local i = 1
	fullVia = transport
	local function step()
		if ns.transport ~= transport then return end
		if i > parts then
			fullVia = nil
			lastFullAnswer = GetTime()
			return
		end
		if transport:QueueLength() < FULL_QUEUE then
			local recs = {}
			for n = (i - 1) * FULL_PART + 1, math.min(i * FULL_PART, #all) do
				local m = all[n]
				recs[#recs + 1] = format("%s%02d%s%s", strgsub(m.full, "[|,]", ""), math.min(m.level, 99),
					digit(m.class), digit(rankNo(m.rank)))
			end
			ns.SendBody(ns.PREFIX_SYNC, format("F|%s|%d|%d|%s|%s", ns.myTag, i, parts, rankText, tconcat(recs, ",")))
			i = i + 1
		end
		C_Timer.After(1, step)
	end
	step()
end

local function claimFull(token)
	if fullToken ~= token or not canSend() or not ns.myTag then return end
	fullToken = nil
	lastFullAnswer = GetTime()
	ns.SendBody(ns.PREFIX_SYNC, "B|" .. ns.myTag)
	ns.Roster.Request()
	C_Timer.After(COLLECT_DELAY + 1, sendFull)
end

ns.handlers.V = function(body, _, key)
	local tags = strmatch(body, "^V|([^|]*)$")
	if not tags or not ns.link or key == ns.myKey then return end
	local now = GetTime()
	for tag in strgmatch(tags, "[^,]+") do
		if tag == ns.myTag then
			if not fullToken and fullVia ~= ns.transport and now - lastFullAnswer >= FULL_ANSWER_GAP then
				local token = {}
				fullToken = token
				if ns.Roster.Publisher() == ns.myKey then
					claimFull(token)
				else
					C_Timer.After(1.5 + math.random() * 3, function() claimFull(token) end)
				end
			end
		elseif ns.link.byTag[tag] then
			lastFullAsk[tag] = now
		end
	end
end

ns.handlers.B = function(body, _, key)
	local tag = strmatch(body, "^B|([^|]*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or key == ns.myKey or ns.Roster.IsMember(tag, key) == false then return end
	if tag == ns.myTag then
		fullToken = nil
		lastFullAnswer = GetTime()
	else
		lastFullAsk[tag] = GetTime()
	end
end

---------------------------------------------------------------------------
-- Diğer guildler
---------------------------------------------------------------------------

local function split(text)
	local t = {}
	for v in strgmatch(text, "[^;]+") do t[#t + 1] = v end
	return t
end

-- Kayıt yeri: yalnız şu anki sohbetin listeleri. Test modunda kayıt yok.
local function savedFor(tag)
	if ns.testMode or not ns.db.linkString then return nil end
	local m = ns.db.members
	if type(m) ~= "table" or m.link ~= ns.db.linkString or type(m.guilds) ~= "table" then
		m = { link = ns.db.linkString, guilds = {} }
		ns.db.members = m
	end
	local s = m.guilds[tag]
	if type(s) ~= "table" then
		s = {}
		m.guilds[tag] = s
	end
	return s
end

---------------------------------------------------------------------------
-- Addonu kullananlar. Kayıt: seen = kendimiz duyduk, told = o guildden biri söyledi ([ad] = saat).
-- Başkasına yalnız kendi duyduklarımız eklenir; yoksa addonu silen biri söylene söylene hep listede kalırdı.
---------------------------------------------------------------------------

local function userTable(s, field)
	if type(s[field]) ~= "table" then s[field] = {} end
	return s[field]
end

local function fresh(t, key)
	local at = type(t) == "table" and t[key]
	return type(at) == "number" and time() - at < USER_KEEP
end

function Members.HasAddon(tag, key)
	if tag == ns.myTag and key == ns.myKey then return true end
	local s = savedFor(tag)
	return s ~= nil and (fresh(s.seen, key) or fresh(s.told, key))
end

local function noteUser(tag, key, field)
	if ns.Roster.IsMember(tag, key) == false then return end
	local s = savedFor(tag)
	if not s then return end
	local known = Members.HasAddon(tag, key)
	userTable(s, field)[key] = time()
	return not known
end

-- Bu kişiden addon mesajı geldi.
function Members.SawUser(tag, key)
	if noteUser(tag, key, "seen") then ns.Signal("MEMBERS_CHANGED", tag) end
end

local function sendUsers(tag, kind, skip)
	local s = savedFor(tag)
	if not s or not canSend() then return end
	local names, used = {}, {}
	local function put(k)
		if used[k] or (skip and skip[k]) or #names >= USER_MAX or ns.Roster.IsMember(tag, k) == false then return end
		used[k] = true
		names[#names + 1] = k
	end
	if tag == ns.myTag then put(ns.myKey) end
	for k in pairs(userTable(s, "seen")) do if fresh(s.seen, k) then put(k) end end
	if kind == "?" then
		for k in pairs(userTable(s, "told")) do if fresh(s.told, k) then put(k) end end
	elseif #names == 0 then
		return
	end
	ns.SendBody(ns.PREFIX_SYNC, format("U|%s|%s|%s", tag, kind, tconcat(names, ",")))
end

ns.handlers.U = function(body, _, key)
	local tag, kind, names = strmatch(body, "^U|([^|]*)|([?+])|([^|]*)$")
	if not tag or not ns.link or not ns.link.byTag[tag] or key == ns.myKey then return end
	local listed, changed = {}, false
	local trusted = ns.Roster.IsMember(tag, key) ~= false
	for k in strgmatch(names, "[^,]+") do
		listed[k] = true
		if trusted and k ~= key and noteUser(tag, k, "told") then changed = true end
	end
	if trusted and listed[key] and noteUser(tag, key, "seen") then changed = true end
	if changed then ns.Signal("MEMBERS_CHANGED", tag) end
	if tag ~= ns.myTag then return end
	if kind == "+" then
		if userHeard then for k in pairs(listed) do userHeard[k] = true end end
	elseif userHeard then
		-- Cevap beklerken ikinci soru: ikisinden birinde eksik olan söylenir.
		for k in pairs(userHeard) do if not listed[k] then userHeard[k] = nil end end
	else
		userHeard = listed
		-- Herkes aynı anda konuşmasın; bu arada başkasının söylediği tekrarlanmaz.
		C_Timer.After(1 + math.random() * 8, function()
			local heard = userHeard
			userHeard = nil
			if heard and ns.myTag == tag then sendUsers(tag, "+", heard) end
		end)
	end
end

local function pollUsers(now)
	for _, g in ipairs(ns.link.guilds) do
		local tag = g.tag
		-- data: o guildden cevap veren biri var (kendi guildimizde hep dolu).
		if data[tag] and now - (lastUserAsk[tag] or -USER_ASK_GAP) >= USER_ASK_GAP then
			lastUserAsk[tag] = now
			sendUsers(tag, "?")
		end
	end
end

local function parseOnline(body)
	local tag, total, ranks, zones, records = strmatch(body, "^O|([^|]*)|(%d+)|([^|]*)|([^|]*)|([^|]*)$")
	if not tag then return nil end
	ranks, zones = split(ranks), split(zones)
	local list = {}
	for name, level, class, rank, zone in strgmatch(records, "([^,:]+):(%d+):(%d+):(%d+):(%d+)") do
		local k, shown = ns.NormalizeName(name)
		-- Üye listesinde olmayan biri çevrimiçi diye gösterilmez.
		if k and #list < MAX_ENTRIES and ns.Roster.IsMember(tag, k) ~= false then
			rank, zone = tonumber(rank), tonumber(zone)
			list[#list + 1] = { key = k, full = shown, level = tonumber(level), class = tonumber(class),
				rank = ranks[rank] or "", rankIndex = rank, zone = zones[zone] or "", tag = tag }
		end
	end
	return tag, list, tonumber(total)
end

ns.handlers.O = function(body, _, key)
	local tag, link = strmatch(body, "^O|([^|]*)|"), ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	if ns.Roster.IsMember(tag, key) == false then return end
	local _, list, total = parseOnline(body)
	if not list then return end
	data[tag] = { list = list, total = total, time = GetTime() }
	last[tag] = { list = list, total = total, at = time() }
	local s = savedFor(tag)
	if s then s.online, s.onlineAt = body, time() end
	askingSince[tag], lastAsk[tag] = nil, nil
	ns.Signal("MEMBERS_CHANGED", tag)
end

-- Bir parçadaki üyeleri okur ve her biri için fn(anahtar, üye) çağırır. Döndürür: parça, parça sayısı
local function parseFull(body, fn)
	local tag, part, parts, ranks, records = strmatch(body, "^F|([^|]*)|(%d+)|(%d+)|([^|]*)|([^|]*)$")
	if not tag then return nil end
	ranks = split(ranks)
	for rec in strgmatch(records, "[^,]+") do
		local name, level, class, rank = strmatch(rec, "^(.-)(%d%d)(%w)(%w)$")
		local k, shown = ns.NormalizeName(name)
		if k and ns.Roster.IsMember(tag, k) ~= false then
			rank = tonumber(rank, 36)
			fn(k, { key = k, full = shown, level = tonumber(level), class = tonumber(class, 36),
				rank = ranks[rank] or "", rankIndex = rank, zone = "", tag = tag, offline = true })
		end
	end
	return tonumber(part), tonumber(parts)
end

ns.handlers.F = function(body, _, key)
	local tag, link = strmatch(body, "^F|([^|]*)|"), ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	if ns.Roster.IsMember(tag, key) == false then return end
	local f = full[tag]
	if not f then
		f = { members = {} }
		full[tag] = f
	end
	-- Parçalar eldeki listenin üzerine yazılır; yenilenirken pencere boşalmaz.
	local got = {}
	local part, parts = parseFull(body, function(k, m) f.members[k], got[k] = m, m end)
	if not part then return end
	-- Baştan sona eksiksiz gelen liste eskisinin yerine geçer: guildden ayrılanlar kalmaz.
	if part == 1 then
		f.new, f.raw, f.last, f.from = {}, {}, 0, key
	end
	if f.new and f.from == key and part == f.last + 1 then
		f.last = part
		f.raw[part] = body
		for k, m in pairs(got) do f.new[k] = m end
	else
		f.new, f.raw = nil, nil
	end
	lastFullAsk[tag] = GetTime()
	if part == parts then
		if f.new then
			f.members, f.time = f.new, GetTime()
			local s = savedFor(tag)
			if s then s.full, s.fullAt = f.raw, time() end
		end
		f.new, f.raw = nil, nil
	end
	ns.Signal("MEMBERS_CHANGED", tag)
end

-- Kayıtlı listeleri belleğe alır (girişte ve sohbete bağlanınca).
function Members.LoadSaved()
	local m = ns.db.members
	if type(m) ~= "table" then return end
	if ns.testMode or not ns.link then return end
	if m.link ~= ns.db.linkString or type(m.guilds) ~= "table" then
		ns.db.members = nil
		return
	end
	local now = time()
	for tag, s in pairs(m.guilds) do
		if ns.link.byTag[tag] and type(s) == "table" then
			for _, field in ipairs({ "seen", "told" }) do
				local t = userTable(s, field)
				for k in pairs(t) do if not fresh(t, k) then t[k] = nil end end
			end
			if type(s.online) == "string" and type(s.onlineAt) == "number" then
				local _, list, total = parseOnline(s.online)
				if list then last[tag] = { list = list, total = total, at = s.onlineAt } end
			end
			if type(s.full) == "table" and type(s.fullAt) == "number" then
				local members = {}
				for _, body in ipairs(s.full) do
					if type(body) == "string" then parseFull(body, function(k, v) members[k] = v end) end
				end
				if next(members) then
					full[tag] = { members = members, time = GetTime() - math.max(0, now - s.fullAt) }
				end
			end
		end
	end
end

local function pollFull(now)
	local ask
	for _, g in ipairs(ns.link.guilds) do
		local tag = g.tag
		local f, d = full[tag], data[tag]
		-- Önce çevrimiçiler: onlar gelmeden (o guildden cevap veren yokken) uzun liste istenmez.
		if tag ~= ns.myTag and d and now - d.time < EXPIRE_AFTER and (not f or not f.time or now - f.time >= FULL_REFRESH)
			and now - (lastFullAsk[tag] or -1000) >= FULL_ASK_GAP then
			lastFullAsk[tag] = now
			ask = ask and (ask .. "," .. tag) or tag
		end
	end
	if ask then ns.SendBody(ns.PREFIX_SYNC, "V|" .. ask) end
end

local function poll()
	local now = GetTime()
	if ns.myTag and now - lastOwnRefresh >= OWN_REFRESH then
		lastOwnRefresh = now
		ns.Roster.Request()
	end
	if canSend() and not ns.testMode then
		local ask
		for _, g in ipairs(ns.link.guilds) do
			local tag = g.tag
			local d = data[tag]
			if tag ~= ns.myTag and (not d or now - d.time >= REFRESH_AFTER) then
				askingSince[tag] = askingSince[tag] or now
				if now - (lastAsk[tag] or -1000) >= ASK_GAP then
					lastAsk[tag] = now
					ask = ask and (ask .. "," .. tag) or tag
				end
			end
		end
		if ask then ns.SendBody(ns.PREFIX_SYNC, "W|" .. ask) end
		pollFull(now)
		pollUsers(now)
	end
	-- Süresi dolan bilgi ve "bilgi alınamıyor" yazısı da güncellensin.
	ns.Signal("MEMBERS_CHANGED")
end

---------------------------------------------------------------------------
-- Dışarıya açık
---------------------------------------------------------------------------

-- Taze bilgi yoksa son bilinen liste. Uzun süre geçtiyse ya da soruya cevap gelmediyse kimse çevrimiçi
-- sayılmaz (list boş kalır, son görülenler gone'da).
local function lastKnown(tag, why)
	local l = tag ~= ns.myTag and not ns.testMode and last[tag]
	if not l then return nil end
	local trusted = why == "waiting" and time() - l.at <= ONLINE_TRUST
	return { list = trusted and l.list or {}, gone = not trusted and l.list or nil, total = l.total, at = l.at, old = true }
end

-- Döndürür: { list, total, time } | son bilinen { list, total, at, old = true } ya da nil, "waiting" ya da "none"
function Members.Get(tag)
	local d = data[tag]
	if d and (tag == ns.myTag or ns.testMode or GetTime() - d.time < EXPIRE_AFTER) then return d end
	local since = askingSince[tag]
	local why = (since and GetTime() - since >= NO_ANSWER_AFTER) and "none" or "waiting"
	return lastKnown(tag, why), why
end

local running = false
local function loop()
	if not watching or not ns.link then
		running = false
		return
	end
	C_Timer.After(TICK, loop)
	poll()
end

-- Çevrimdışı üyeler (Get ile birlikte kullanılır). Döndürür: liste, hepsi geldi mi
function Members.Offline(tag)
	local d = Members.Get(tag)
	if not d then return {}, false end
	if tag == ns.myTag then return d.offline or {}, true end
	local f = full[tag]
	if not f and not d.gone then return {}, ns.testMode end
	local skip, list = {}, {}
	for _, m in ipairs(d.list) do skip[m.key] = true end
	for k, m in pairs(f and f.members or {}) do
		if not skip[k] and ns.Roster.IsMember(tag, k) ~= false then
			list[#list + 1] = m
			skip[k] = true
		end
	end
	-- Son görülen çevrimiçiler: bütün liste hiç gelmediyse onlar da görünsün.
	for _, m in ipairs(d.gone or {}) do
		if not skip[m.key] and ns.Roster.IsMember(tag, m.key) ~= false then
			list[#list + 1] = { key = m.key, full = m.full, level = m.level, class = m.class, rank = m.rank,
				rankIndex = m.rankIndex, zone = "", tag = tag, offline = true }
		end
	end
	return list, f ~= nil and f.time ~= nil
end

-- Pencerede "Çevrimdışı üyeleri de göster" işaretlendi / kaldırıldı.
function Members.WantOffline(on)
	wantFull = on
	if not watching then return end
	updateOwn()
	poll()
end

-- Pencere açılınca true, kapanınca false.
function Members.Watch(on)
	watching = on and ns.link ~= nil
	wipe(askingSince)
	if not watching then return end
	updateOwn()
	-- Zamanlayıcı tek olsun: pencere kapanıp hemen açılırsa eskisi sürer.
	if running then return poll() end
	running = true
	loop()
end

ns.Listen("ROSTER_CHANGED", function(tag)
	if watching and tag == ns.myTag then updateOwn() end
end)

ns.Listen("LINK_CHANGED", function(link)
	wipe(data); wipe(lastAsk); wipe(askingSince)
	lastAnswer, answerToken = -1000, nil
	wipe(full); wipe(lastFullAsk); wipe(last); wipe(lastUserAsk)
	userHeard = nil
	if link then Members.LoadSaved() else ns.db.members = nil end
	lastFullAnswer, fullToken = -1000, nil
	if link and link.isTest then
		local list = {}
		for i, full in ipairs(ns.FakeMemberNames()) do
			list[i] = { key = (ns.NormalizeName(full)), full = full, level = 40 + i, class = i % 11 + 1,
				rank = "Test", rankIndex = 1, zone = "Stratholme", tag = ns.Link.TEST_TAG }
		end
		data[ns.Link.TEST_TAG] = { list = list, total = #list, time = GetTime() }
	end
end)
