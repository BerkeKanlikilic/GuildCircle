-- Core: ayarlar, olaylar, isimler, protokol (çerçeveleme, parçalama, birleştirme), mesaj geçmişi,
-- tekrar önleme, gönderme ve komutlar.
--
-- Protokol (her yük en çok 255 bayt):
--   v1|<gövde>                        tek parça
--   v1|C|<pid>|<i>|<n>|<gövde parçası>  uzun gövde n parçaya bölünür, alıcıda birleşir
-- Gövde türleri: M (sohbet), H (merhaba), Q (üye listesi isteği), R (üye listesi). Bkz. Roster.lua.
--   M|<id>|<guild etiketi>|<sınıf no>|<metin>
--   Gönderen guild lideriyse id "+L", officer ise "+O" ile biter (eski sürümler id'yi olduğu gibi kullanır).
local ADDON, ns = ...
local L = ns.L

local _G = _G
local type, tostring, tonumber, select, pairs, ipairs = type, tostring, tonumber, select, pairs, ipairs
local format, strsub, strbyte, strfind, strmatch, strlower, strgsub = string.format, string.sub, string.byte,
	string.find, string.match, string.lower, string.gsub
local tconcat, tremove, wipe = table.concat, table.remove, wipe
local floor, ceil, random = math.floor, math.ceil, math.random
local GetTime, time = GetTime, time
local C_Timer = C_Timer

ns.PREFIX_CHAT = "GCircle"
ns.PREFIX_SYNC = "GCircleS"
ns.MAX_PAYLOAD = 255
ns.MAX_TEXT = 255
ns.HISTORY_SIZE = 200

local HEADER = "v1|"
local HEADER_LEN = 3

---------------------------------------------------------------------------
-- Yazdırma
---------------------------------------------------------------------------

function ns.Print(fmt, ...)
	local msg = fmt
	if select("#", ...) > 0 then msg = format(fmt, ...) end
	DEFAULT_CHAT_FRAME:AddMessage(L.PREFIX .. msg)
end
local Print = ns.Print

---------------------------------------------------------------------------
-- Olaylar ve iç sinyaller
---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local eventHandlers = {}

-- Forever'da olmayan bir olayı kaydetmek hata verir: korumalı kaydet.
function ns.On(event, fn)
	local list = eventHandlers[event]
	if not list then
		if not pcall(eventFrame.RegisterEvent, eventFrame, event) then return false end
		list = {}
		eventHandlers[event] = list
	end
	list[#list + 1] = fn
	return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	local list = eventHandlers[event]
	for i = 1, #list do list[i](...) end
end)

local listeners = {}
function ns.Listen(signal, fn)
	local list = listeners[signal]
	if not list then list = {}; listeners[signal] = list end
	list[#list + 1] = fn
end

function ns.Signal(signal, ...)
	local list = listeners[signal]
	if not list then return end
	for i = 1, #list do list[i](...) end
end

---------------------------------------------------------------------------
-- Ayarlar (SavedVariables: ayarlar, anahtar ve diğer guildlerin son bilinen üye listeleri: Members.lua)
---------------------------------------------------------------------------

local DEFAULTS = {
	mode = "popout",          -- "popout" | "tab"
	tabID = nil,              -- sekme modunda yazılan sohbet penceresi
	tabName = nil,            -- o pencerenin adı (numara karaktere göre değişebilir)
	color = { r = 0.55, g = 0.85, b = 1.0 },
	fullNames = true,         -- ad + soyad
	popout = { w = 440, h = 220, shown = true, locked = false },
	minimap = { angle = 200, hide = false },
	mini = { shown = true },   -- küçük durum kutusu; point kaydedilir
	onboarded = false,
	language = "auto",        -- "auto" | "en" | "tr"        -- tanıtım penceresi bir kez gösterildi mi
	linkString = nil,
}

local function fillDefaults(dst, src)
	for k, v in pairs(src) do
		if dst[k] == nil then
			if type(v) == "table" then
				dst[k] = {}
				fillDefaults(dst[k], v)
			else
				dst[k] = v
			end
		elseif type(v) == "table" and type(dst[k]) == "table" then
			fillDefaults(dst[k], v)
		end
	end
end

---------------------------------------------------------------------------
-- İsimler
--
-- Forever'da gönderen "Aren Vale" ya da "Aren Vale-Sunucu" gelir, UnitName "Aren" döner; karakter adında
-- boşluk olamaz. Anahtar = ilk boşluktan önceki ad (+ başka sunucudaysa "-Sunucu"). Üye doğrulama,
-- ignore, oyuncu linkleri ve tekrar önleme hep bu anahtarı kullanır; tam ad yalnız gösterim içindir.
---------------------------------------------------------------------------

local myRealm
local normKey, normFull = {}, {}
local normCount = 0

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end
ns.IsSecret = isSecret

-- Döndürür: anahtar ("Aren" ya da "Aren-Sunucu"), gösterim adı ("Aren Vale")
function ns.NormalizeName(full)
	if type(full) ~= "string" or full == "" or isSecret(full) then return nil end
	local key = normKey[full]
	if key then return key, normFull[full] end
	local base, realm = strmatch(full, "^(.-)%-([^%-]+)$")
	if not base or base == "" then base, realm = full, nil end
	local name = strmatch(base, "^(%S+)") or base
	local shown = base
	if realm then
		realm = strgsub(realm, "%s", "")
		if myRealm and realm ~= myRealm and realm ~= "" then
			key = name .. "-" .. realm
			shown = base .. "-" .. realm
		end
	end
	key = key or name
	if normCount >= 5000 then
		wipe(normKey); wipe(normFull); normCount = 0
	end
	normKey[full], normFull[full] = key, shown
	normCount = normCount + 1
	return key, shown
end

local function updateIdentity()
	myRealm = GetNormalizedRealmName and GetNormalizedRealmName() or myRealm
	wipe(normKey); wipe(normFull); normCount = 0
	local first, second = UnitName("player")
	if type(first) == "string" and not isSecret(first) then
		ns.myFull = (type(second) == "string" and second ~= "" and not isSecret(second)) and (first .. " " .. second) or first
		ns.myKey = (ns.NormalizeName(first))
	end
	local _, _, classID = UnitClass("player")
	ns.myClassID = classID or 0
end

-- Bizim çizdiğimiz yazılar kullanıcının sohbet fontunu kullanır: oyunun varsayılan fontları Türkçe harfleri
-- göstermeyebilir, sohbet fontu (kullanıcı ne seçtiyse) sohbette zaten doğru görünüyor.
function ns.ChatFont()
	local f = DEFAULT_CHAT_FRAME
	if f and f.GetFont then
		local path, size, flags = f:GetFont()
		if type(path) == "string" and path ~= "" then return path, size, flags end
	end
	return nil
end

function ns.ApplyChatFont(obj, size)
	local path, chatSize, flags = ns.ChatFont()
	if path and obj and obj.SetFont then
		obj:SetFont(path, size or chatSize or 14, flags or "")
	end
end

function ns.IsIgnored(key)
	local fl = C_FriendList
	if fl and fl.IsIgnored then
		local ok, ignored = pcall(fl.IsIgnored, key)
		return ok and ignored == true
	end
	return false
end

---------------------------------------------------------------------------
-- Kimlikler ve tekrar önleme
---------------------------------------------------------------------------

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local ID_SPACE = 36 ^ 5
local idCounter = random(0, ID_SPACE - 1)
local idDigits = {}

local function base36(n)
	local i = 0
	repeat
		local d = n % 36
		i = i + 1
		idDigits[i] = strsub(B36, d + 1, d + 1)
		n = floor(n / 36)
	until n == 0
	-- ters çevir (yerinde)
	for a = 1, floor(i / 2) do
		local b = i - a + 1
		idDigits[a], idDigits[b] = idDigits[b], idDigits[a]
	end
	return tconcat(idDigits, "", 1, i)
end

function ns.NextID()
	idCounter = (idCounter + 1) % ID_SPACE
	return base36(idCounter)
end

local SEEN_SIZE = 256
local seenRing, seenSet, seenPos = {}, {}, 0

-- Anahtar daha önce görüldüyse true; görülmediyse kaydeder ve false döner.
function ns.SeenBefore(key)
	if seenSet[key] then return true end
	seenPos = seenPos % SEEN_SIZE + 1
	local old = seenRing[seenPos]
	if old then seenSet[old] = nil end
	seenRing[seenPos] = key
	seenSet[key] = true
	return false
end

---------------------------------------------------------------------------
-- Mesaj geçmişi: sabit boyutlu halka, satır tabloları yeniden kullanılır.
-- Görüntüleyiciler kayıt tablosunu saklamamalı (üzerine yazılır).
---------------------------------------------------------------------------

local hist, histStart, histCount = {}, 1, 0

local function historyPush(t, key, full, sender, tag, classID, text, isSelf, role)
	local size = ns.HISTORY_SIZE
	local idx
	if histCount < size then
		idx = (histStart - 1 + histCount) % size + 1
		histCount = histCount + 1
	else
		idx = histStart
		histStart = histStart % size + 1
	end
	local e = hist[idx]
	if not e then e = {}; hist[idx] = e end
	e.time, e.key, e.full, e.sender, e.tag, e.class, e.text, e.self = t, key, full, sender, tag, classID, text, isSelf
	e.role = role
	return e
end

local function historyClear()
	wipe(hist)
	histStart, histCount = 1, 0
end

function ns.HistoryCount() return histCount end

function ns.HistoryIterate(fn, arg)
	local size = ns.HISTORY_SIZE
	for i = 0, histCount - 1 do
		fn(arg, hist[(histStart - 1 + i) % size + 1])
	end
end

---------------------------------------------------------------------------
-- Metin temizleme: kontrol karakterleri atılır, "|" kaçış kodlarından yalnız renk (|c |r) ve izinli
-- link türleri kalır; gerisi kaçırılır (doku, yeni satır, sahte linkler çalışmaz).
---------------------------------------------------------------------------

local allowedLink = { item = true, spell = true, quest = true, achievement = true, enchant = true,
	currency = true, player = true }
local sanParts = {}

local function sanitize(text)
	text = strgsub(text, "%c", "")
	if not strfind(text, "|", 1, true) then return text end
	wipe(sanParts)
	local n, pos = 0, 1
	while true do
		local s = strfind(text, "|", pos, true)
		if not s then
			n = n + 1; sanParts[n] = strsub(text, pos)
			break
		end
		n = n + 1; sanParts[n] = strsub(text, pos, s - 1)
		local c = strsub(text, s + 1, s + 1)
		n = n + 1
		if c == "|" then
			sanParts[n] = "||"
			pos = s + 2
		elseif c == "c" or c == "r" or c == "h" then
			sanParts[n] = "|"
			pos = s + 1
		elseif c == "H" then
			local linkType = strmatch(text, "^(%a+):", s + 2)
			sanParts[n] = (linkType and allowedLink[linkType]) and "|" or "||"
			pos = s + 1
		else
			sanParts[n] = "||"
			pos = s + 1
		end
	end
	return tconcat(sanParts, "", 1, n)
end
ns.Sanitize = sanitize

-- UTF-8 karakterini bölmeden en çok max bayta kısaltır.
function ns.TruncateUTF8(text, max)
	if #text <= max then return text end
	local cut = max
	while cut > 0 do
		local b = strbyte(text, cut + 1)
		if not b or b < 128 or b >= 192 then break end
		cut = cut - 1
	end
	return strsub(text, 1, cut)
end

---------------------------------------------------------------------------
-- Çerçeveleme ve parçalama
---------------------------------------------------------------------------

-- Gövdeyi bir ya da daha çok yüke çevirip her biri için fn(a, b, yük) çağırır.
function ns.ForEachFrame(body, maxParts, fn, a, b)
	local max = ns.MAX_PAYLOAD
	if #body + HEADER_LEN <= max then
		fn(a, b, HEADER .. body)
		return true
	end
	local pid = ns.NextID()
	-- "v1|C|" + pid + "|" + i(3) + "|" + n(3) + "|"
	local partSize = max - (5 + #pid + 1 + 3 + 1 + 3 + 1)
	local total = ceil(#body / partSize)
	if total > maxParts then return false end
	for i = 1, total do
		fn(a, b, format("v1|C|%s|%d|%d|%s", pid, i, total, strsub(body, (i - 1) * partSize + 1, i * partSize)))
	end
	return true
end

local MAX_PARTS = { [ns.PREFIX_CHAT] = 4, [ns.PREFIX_SYNC] = 200 }

local function transportSend(transport, prefix, payload)
	transport:Send(prefix, payload)
end

function ns.SendBody(prefix, body)
	local t = ns.transport
	if not t then return false end
	return ns.ForEachFrame(body, MAX_PARTS[prefix] or 4, transportSend, t, prefix)
end

---------------------------------------------------------------------------
-- Alma: parça birleştirme (tablolar havuzdan) ve dağıtım
---------------------------------------------------------------------------

local assemblies, asmCount, asmPool = {}, 0, {}
local MAX_ASSEMBLIES = 40
local ASSEMBLY_TTL = 60

local function releaseAssembly(akey, a)
	assemblies[akey] = nil
	asmCount = asmCount - 1
	wipe(a.parts)
	asmPool[#asmPool + 1] = a
end

local function pruneAssemblies(now)
	local oldestKey, oldest
	for akey, a in pairs(assemblies) do
		if now - a.stamp > ASSEMBLY_TTL then
			releaseAssembly(akey, a)
		elseif not oldest or a.stamp < oldest.stamp then
			oldestKey, oldest = akey, a
		end
	end
	if asmCount >= MAX_ASSEMBLIES and oldest then releaseAssembly(oldestKey, oldest) end
end

ns.handlers = {}
local newerVersionNoted = false

local function dispatch(prefix, body, sender, key, full)
	local h = ns.handlers[strsub(body, 1, 1)]
	if h then h(body, sender, key, full, prefix) end
end
ns.Dispatch = dispatch

-- Transport'lar gelen her yükü buraya verir.
function ns.OnPayload(prefix, payload, sender)
	if strsub(payload, 1, HEADER_LEN) ~= HEADER then
		if not newerVersionNoted and strmatch(payload, "^v%d+|") then
			newerVersionNoted = true
			Print(L.LINK_NEWER)
		end
		return
	end
	local key, full = ns.NormalizeName(sender)
	if not key then return end

	if strbyte(payload, 4) ~= 67 or strbyte(payload, 5) ~= 124 then -- "C|" değil: tek parça
		dispatch(prefix, strsub(payload, 4), sender, key, full)
		return
	end

	local pid, i, n, part = strmatch(payload, "^v1|C|([^|]+)|(%d+)|(%d+)|(.*)$")
	i, n = tonumber(i), tonumber(n)
	if not pid or not i or not n or i < 1 or i > n or n > (MAX_PARTS[prefix] or 4) then return end
	local now = GetTime()
	local akey = key .. "\001" .. pid
	local a = assemblies[akey]
	if not a then
		if asmCount >= MAX_ASSEMBLIES then pruneAssemblies(now) end
		a = tremove(asmPool)
		if not a then a = { parts = {} } end
		a.total, a.got = n, 0
		assemblies[akey] = a
		asmCount = asmCount + 1
	elseif a.total ~= n then
		return
	end
	a.stamp = now
	if not a.parts[i] then
		a.parts[i] = part
		a.got = a.got + 1
	end
	if a.got == a.total then
		local body = tconcat(a.parts, "", 1, a.total)
		releaseAssembly(akey, a)
		dispatch(prefix, body, sender, key, full)
	end
end

---------------------------------------------------------------------------
-- Sohbet mesajları (M)
---------------------------------------------------------------------------

-- Göndereni elimizdeki listede bulunmayan mesajlar kısa süre bekletilir (guilde yeni girmiş olabilir);
-- o guildin yeni listesi gelince bir kez daha denenir.
local pending = {}
local MAX_PENDING = 50
local PENDING_TTL = 120
local replaying = false

local function queuePending(tag, body, sender)
	if #pending >= MAX_PENDING then tremove(pending, 1) end
	pending[#pending + 1] = { tag = tag, body = body, sender = sender, stamp = GetTime() }
end

function ns.ReplayPending(tag)
	if #pending == 0 then return end
	local keep = {}
	local ready = {}
	for _, p in ipairs(pending) do
		if p.tag == tag then ready[#ready + 1] = p else keep[#keep + 1] = p end
	end
	pending = keep
	local now = GetTime()
	replaying = true
	for _, p in ipairs(ready) do
		local key, full = ns.NormalizeName(p.sender)
		if key and now - p.stamp <= PENDING_TTL then dispatch(ns.PREFIX_CHAT, p.body, p.sender, key, full) end
	end
	replaying = false
end

-- sender: sunucunun verdiği ham ad ("Aren Vale"); oyuncu linki ve fısıltı bununla çalışır (Blizzard gibi).
local function receiveChat(key, full, sender, tag, classID, text, role)
	text = ns.TruncateUTF8(sanitize(text), 1000)
	if text == "" then return end
	local e = historyPush(time(), key, full, sender, tag, classID, text, key == ns.myKey, role)
	ns.Signal("CHAT", e)
end

ns.handlers.M = function(body, sender, key, full)
	local id, tag, cls, text = strmatch(body, "^M|([^|]*)|([^|]*)|([^|]*)|(.*)$")
	if not id or text == "" then return end
	local link = ns.link
	if not link or not link.byTag[tag] then return end
	local member = ns.Roster.IsMember(tag, key)
	-- Başka guildin listesi hiç gelmediyse mesaj bekletilmez, hemen gösterilir: büyük bir guildin listesi
	-- yarım dakikadan uzun sürebiliyor. Liste gelene kadar gönderen zaten doğrulanamaz.
	if not member and (member == false or tag == ns.myTag) then
		if not replaying then queuePending(tag, body, sender) end
		return
	end
	ns.Members.SawUser(tag, key)
	if ns.IsIgnored(key) then return end
	if ns.SeenBefore(key .. ":" .. id) then return end
	local role = strmatch(id, "%+([LO])$")
	if role == "L" and tag == ns.myTag then
		-- Kendi guildimizin liderini oyundan biliyoruz: başkası lider görünemez.
		local leader = ns.Roster.OwnLeader()
		if leader and leader ~= key then role = nil end
	end
	receiveChat(key, full, sender, tag, tonumber(cls), text, role)
end

---------------------------------------------------------------------------
-- Gönderme
---------------------------------------------------------------------------

local lastSend = -10

-- Kendi rütbemiz: "+L" lider, "+O" officer (oyunun officer saydığı rütbeler), yoksa "".
local function roleSuffix()
	local _, _, rank = GetGuildInfo("player")
	if type(rank) == "number" and not isSecret(rank) and rank == 0 then return "+L" end
	if C_GuildInfo and C_GuildInfo.IsGuildOfficer then
		local officer = C_GuildInfo.IsGuildOfficer()
		if not isSecret(officer) and officer == true then return "+O" end
	end
	return ""
end

-- Döndürür: true gönderildi (kuyruğa alındı) | false, sebep ("rate" vb.)
function ns.SendChat(text)
	text = strgsub(strgsub(text or "", "%c", ""), "^%s+", "")
	text = strgsub(text, "%s+$", "")
	if text == "" then Print(L.EMPTY_MESSAGE); return false, "empty" end
	if not ns.link then Print(L.NOT_LINKED); return false, "link" end
	-- Girişteki ilk saniyeler: "rate" gibi davran ki yazılan metin kutuda kalsın.
	if not ns.transport then Print(L.JOINING); return false, "rate" end
	if not ns.myTag then Print(L.NOT_IN_LINKED_GUILD, ns.myGuild or L.NONE); return false, "guild" end
	local now = GetTime()
	if now - lastSend < 1 then Print(L.RATE_LIMIT); return false, "rate" end
	lastSend = now
	text = ns.TruncateUTF8(text, ns.MAX_TEXT)
	if not ns.transport:IsReady() then Print(L.NOT_READY) end
	-- Kendi mesajımızı burada göstermiyoruz: kanaldan geri geldiğinde görünür (tek doğruluk kaynağı).
	ns.SendBody(ns.PREFIX_CHAT, format("M|%s%s|%s|%d|%s", ns.NextID(), roleSuffix(), ns.myTag, ns.myClassID or 0, text))
	return true
end

---------------------------------------------------------------------------
-- Bağlantı ve taşıma yönetimi
---------------------------------------------------------------------------

ns.testMode = false

function ns.UpdateMyTag()
	local guild = IsInGuild() and GetGuildInfo("player") or nil
	if guild and isSecret(guild) then guild = nil end
	ns.myGuild = guild
	local tag
	local link = ns.link
	if link then
		if guild then
			local g = link.byName[guild]
			tag = g and g.tag
		end
		if not tag and link.isTest then tag = link.guilds[1].tag end
	end
	if tag ~= ns.myTag then
		ns.myTag = tag
		ns.Signal("MYTAG_CHANGED", tag)
	end
end

local ourChannels = {}

function ns.IsOurChannel(base, full)
	if type(base) == "string" and base ~= "" and not isSecret(base) and ourChannels[strlower(base)] then
		return true
	end
	if type(full) == "string" and full ~= "" and not isSecret(full) then
		local stripped = strmatch(full, "^%d+%.%s*(.+)$") or full
		if ourChannels[strlower(stripped)] then return true end
	end
	return false
end

local function stopTransport()
	if ns.transport then
		ns.transport:Stop()
		ns.transport = nil
	end
end

local shownLinkID            -- geçmişteki mesajların ait olduğu sohbet

function ns.ActivateLink()
	stopTransport()
	local link
	if ns.testMode then
		link = ns.Link.TestLink()
	elseif ns.db.linkString then
		link = ns.Link.Decode(ns.db.linkString)
	end
	ns.link = link
	-- Sohbetten ayrılınca ya da başka sohbete geçince eski mesajlar ekranda kalmasın.
	local linkID = link and (ns.testMode and "test" or ns.db.linkString) or nil
	if linkID ~= shownLinkID then
		shownLinkID = linkID
		historyClear()
		wipe(pending)
		ns.Signal("HISTORY_CLEARED")
	end
	ns.UpdateMyTag()
	if link then
		ourChannels[strlower(link.channel)] = true
		if ns.testMode then
			ns.transport = ns.NewLoopbackTransport()
		else
			ns.transport = ns.NewChannelTransport(link.channel, link.password)
		end
		ns.transport:Start()
		if not ns.myTag then Print(L.NOT_IN_LINKED_GUILD, ns.myGuild or L.NONE) end
	end
	ns.Signal("LINK_CHANGED", link)
end

-- Oyuna girişte, kanala bağlanmadan önce: pencereler kayıtlı sohbeti hemen tanısın ("Bağlanıyor" görünür).
local function loadLink()
	if not ns.db.linkString then return end
	ns.link = ns.Link.Decode(ns.db.linkString)
	if not ns.link then return end
	shownLinkID = ns.db.linkString
	ns.UpdateMyTag()
	ns.Members.LoadSaved()
end

-- Kullanıcı yeni anahtar verdi (Link.lua çağırır). Döndürür: true | false, hata metni
function ns.SetLinkString(str)
	local link, err = ns.Link.Decode(str)
	if not link then return false, err end
	if not ns.testMode and ns.link and ns.db.linkString == link.canonical then
		return false, L.LINK_SAME
	end
	ns.db.linkString = link.canonical
	ns.testMode = false
	ns.ActivateLink()
	Print(L.LINK_OK, ns.Link.Describe(link))
	return true
end

-- Dil seçimi (yalnız ayarlardan) kaydedilir; metinler arayüz yeniden yüklenince değişir.
function ns.SetLanguage(code)
	if code ~= "en" and code ~= "tr" then return end
	ns.db.language = code
end

function ns.LeaveLink()
	ns.db.linkString = nil
	ns.testMode = false
	ns.ActivateLink()
	Print(L.LEFT)
end

function ns.SetTestMode(on)
	if on == ns.testMode then return end
	ns.testMode = on
	ns.ActivateLink()
	Print(on and L.TEST_ON or L.TEST_OFF)
end

---------------------------------------------------------------------------
-- Sohbet filtresi: yalnız bizim kanalın bildirimleri ve düz metinleri gizlenir.
---------------------------------------------------------------------------

local function channelFilter(_, _, ...)
	local full, base = (select(4, ...)), (select(9, ...))
	if ns.IsOurChannel(base, full) then return true end
	return false
end

local function installFilters()
	local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
	if not add then return end
	add("CHAT_MSG_CHANNEL_NOTICE", channelFilter)
	add("CHAT_MSG_CHANNEL_NOTICE_USER", channelFilter)
	add("CHAT_MSG_CHANNEL", channelFilter)
end

---------------------------------------------------------------------------
-- Olay bağlantıları
---------------------------------------------------------------------------

ns.On("ADDON_LOADED", function(name)
	if name ~= ADDON then return end
	GuildCircleDB = GuildCircleDB or {}
	if (GuildCircleDB.schema or 1) < 2 then
		-- 0.5.1 ve öncesi "fullNames = false" varsayılanını kaydediyordu; ses ayarı kaldırıldı.
		GuildCircleDB.fullNames, GuildCircleDB.sound = nil, nil
		GuildCircleDB.schema = 2
	end
	fillDefaults(GuildCircleDB, DEFAULTS)
	ns.db = GuildCircleDB
	ns.ApplyLanguage(ns.db.language)
	for _, prefix in ipairs({ ns.PREFIX_CHAT, ns.PREFIX_SYNC }) do
		C_ChatInfo.RegisterAddonMessagePrefix(prefix)
	end
	installFilters()
	ns.Signal("DB_READY")
end)

ns.On("PLAYER_LOGIN", function()
	updateIdentity()
	loadLink()
	Print(L.LOADED)
end)

local started = false
ns.On("PLAYER_ENTERING_WORLD", function()
	if started then return end
	started = true
	-- Genel kanallar (General, Trade...) önce otursun ki bizim kanal onların numarasını almasın.
	C_Timer.After(5, function()
		updateIdentity()
		ns.ActivateLink()
	end)
end)

ns.On("PLAYER_GUILD_UPDATE", function() ns.UpdateMyTag() end)

ns.On("CHAT_MSG_ADDON", function(prefix, text, chatType, sender, target, zoneID, localID, channelName)
	if prefix ~= ns.PREFIX_CHAT and prefix ~= ns.PREFIX_SYNC then return end
	local t = ns.transport
	if t and t.OnAddonMessage then
		t:OnAddonMessage(prefix, text, chatType, sender, target, localID, channelName)
	end
end)

local function onNotice(notice, _, _, full, _, _, _, _, base)
	local t = ns.transport
	if t and t.OnChannelNotice and ns.IsOurChannel(base, full) then
		t:OnChannelNotice(notice, base, full)
	end
end
ns.On("CHAT_MSG_CHANNEL_NOTICE", onNotice)
ns.On("CHAT_MSG_CHANNEL_NOTICE_USER", onNotice)

---------------------------------------------------------------------------
-- Komutlar
---------------------------------------------------------------------------

local function openChat(text)
	local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
	if open then open(text) end
end

-- "/gc " yazılınca sohbet kutusu GuildCircle'a döner (DisplayTab.lua). Buraya tek başına "/gc" (pencere)
-- ve makrolar gelir. "/gcc" eski ad.
SLASH_GUILDCIRCLECHAT1 = "/gc"
SLASH_GUILDCIRCLECHAT2 = "/gcc"
SlashCmdList.GUILDCIRCLECHAT = function(msg)
	msg = msg or ""
	if strmatch(msg, "^%s*$") then ns.Main.Toggle(); return end
	local ok, why = ns.SendChat(msg)
	if not ok and why == "rate" then
		-- Metin kaybolmasın: sohbet kutusunu aynı komutla yeniden aç.
		C_Timer.After(0, function() openChat("/gc " .. msg) end)
	end
end

local function printHelp()
	for _, line in ipairs(L.HELP) do Print(line) end
end

SLASH_GUILDCIRCLE1 = "/guildcircle"
SlashCmdList.GUILDCIRCLE = function(msg)
	local cmd, rest = strmatch(msg or "", "^%s*(%S*)%s*(.-)%s*$")
	-- Yalnız A-Z küçültülür: strlower Türkçe harflerin baytlarını bozabiliyor.
	cmd = strgsub(cmd or "", "[A-Z]", strlower)
	if cmd == "" then
		ns.Main.Toggle()
	elseif cmd == "sohbet" or cmd == "chat" or cmd == "show" then
		ns.Main.OpenChat()
	elseif cmd == "tanıtım" or cmd == "tanitim" or cmd == "intro" then
		ns.Main.Show("welcome")
	elseif cmd == "yardım" or cmd == "yardim" or cmd == "help" then
		printHelp()
	elseif cmd == "create" then
		ns.Link.ShowCreate()
	elseif cmd == "join" then
		if rest ~= "" then
			local ok, err = ns.SetLinkString(rest)
			if not ok then Print(err) else ns.Main.Show("linked") end
		else
			ns.Link.ShowJoin()
		end
	elseif cmd == "key" or cmd == "anahtar" then
		ns.Link.ShowKey()
	elseif cmd == "leave" then
		ns.Main.Show("leave")
	elseif cmd == "members" or cmd == "roster" or cmd == "üyeler" or cmd == "uyeler" then
		ns.RosterWindow.Show()
	elseif cmd == "status" or cmd == "durum" then
		ns.PrintStatus()
	elseif cmd == "ayarlar" or cmd == "settings" or cmd == "config" or cmd == "options" then
		ns.Options.Open()
	elseif cmd == "test" then
		ns.SetTestMode(strlower(rest) ~= "off")
	elseif cmd == "fake" then
		ns.Fake(rest)
	elseif cmd == "fakeflood" then
		ns.FakeFlood(tonumber(rest))
	else
		printHelp()
	end
end

---------------------------------------------------------------------------
-- Durum
---------------------------------------------------------------------------

local function resultName(r)
	if r == nil then return L.NONE end
	if type(r) == "number" then
		local enum = Enum and Enum.SendAddonMessageResult
		if enum then
			for name, v in pairs(enum) do
				if v == r then return format("%d (%s)", r, name) end
			end
		end
	end
	return tostring(r)
end

function ns.PrintStatus()
	Print(L.STATUS_HEADER)
	if ns.testMode then Print(L.STATUS_TESTMODE) end
	local t, link = ns.transport, ns.link
	if not link or not t then
		Print(L.NOT_LINKED)
		return
	end
	Print(L.STATUS_TRANSPORT, t.kind, link.channel, t:ChannelNumber(), t:IsReady() and L.STATUS_READY or L.STATUS_NOT_READY)
	Print(L.STATUS_QUEUE, t:QueueLength(), resultName(t:LastResult()))
	Print(L.STATUS_ME, ns.myKey or "?", ns.myTag or L.NONE)
	Print(L.STATUS_GUILDS)
	for _, g in ipairs(link.guilds) do
		local info
		if g.tag == ns.myTag then
			info = format(L.STATUS_ROSTER_OWN, ns.Roster.OwnCount())
		else
			local n = ns.Roster.KnownCount(g.tag)
			info = n and format(L.STATUS_ROSTER_KNOWN, n) or L.STATUS_ROSTER_WAIT
		end
		Print(L.STATUS_GUILD, g.tag, g.name, info)
	end
	if ns.myTag then Print(L.STATUS_PUBLISHER, ns.myTag, ns.Roster.Publisher() or L.NONE) end
end
