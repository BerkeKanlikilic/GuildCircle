-- Members: bağlı guildlerin üyeleri (Üyeler penceresi için): çevrimiçi olanlar, istenirse çevrimdışılar da.
--
-- Kendi guildimizi oyundan okuruz. Diğer guildlerinki yalnız biri pencereyi açıkken sorulur; o guildden tek
-- bir addon kullanıcısı cevaplar ve cevabı kanaldaki herkes saklar. Kimse bakmıyorsa hiç mesaj gitmez.
-- Mesajlar (PREFIX_SYNC; bu harfleri bilmeyen eski sürümler yok sayar):
--   W|<etiket,etiket,...>    bu guildlerde kim çevrimiçi?
--   A|<etiket>               ben cevaplıyorum (aynı guildden diğerleri susar)
--   O|<etiket>|<toplam üye>|<rütbe;rütbe;...>|<bölge;bölge;...>|<kayıt,kayıt,...>
--        kayıt = tam ad:seviye:sınıf no:rütbe no:bölge no   (rütbe ve bölge no listelerdeki sıra; 0 = yok)
-- "Çevrimdışı üyeleri de göster" işaretliyken bütün üyeler ayrıca sorulur. Liste uzun olduğu için parça parça
-- ve kuyruk boşaldıkça gönderilir; araya giren çevrimiçi listesi beklemez, isimler geldikçe görünür:
--   V|<etiket,...>           bu guildlerin bütün üyeleri kim?
--   B|<etiket>               ben cevaplıyorum
--   F|<etiket>|<parça>|<parça sayısı>|<rütbe;rütbe;...>|<kayıt,kayıt,...>
--        kayıt = tam ad + seviye (2 hane) + sınıf no (36 tabanında 1 hane) + rütbe no (36 tabanında 1 hane)
-- Üye ve officer notları paylaşılmaz. Hiçbir şey kaydedilmez, yalnız bellekte tutulur.
local _, ns = ...

local pairs, ipairs, tonumber = pairs, ipairs, tonumber
local strmatch, strgmatch, strgsub, format = string.match, string.gmatch, string.gsub, string.format
local tconcat, wipe = table.concat, wipe
local GetTime, C_Timer = GetTime, C_Timer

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

local FULL_REFRESH = 900    -- bütün üyeler listesi bu kadar eskiyince yeniden sorulur
local FULL_ASK_GAP = 40     -- son sorudan ya da son parçadan bu kadar sonra yeniden sorulabilir
local FULL_ANSWER_GAP = 120
local FULL_PART = 50        -- bir parçadaki üye sayısı
local FULL_QUEUE = 3        -- kuyrukta bundan az mesaj kalınca sıradaki parça gönderilir

local data = {}             -- [etiket] = { list = {...}, total = n, time = t }
local lastAsk, askingSince = {}, {}
local lastAnswer, answerToken = -1000, nil
local answerVia, answerMark -- son cevabın gittiği taşıma ve kuyruktaki yeri
local full = {}             -- [etiket] = { members = {ad = üye}, got = n, parts = n, time = tamamlanma zamanı }
local lastFullAsk = {}
local lastFullAnswer, fullToken = -1000, nil
local fullVia               -- bütün üyeler listesi şu an bu taşımadan gönderiliyor
local wantFull = false
local watching = false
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

ns.handlers.O = function(body, _, key)
	local tag, total, ranks, zones, records = strmatch(body, "^O|([^|]*)|(%d+)|([^|]*)|([^|]*)|([^|]*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	if ns.Roster.IsMember(tag, key) == false then return end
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
	data[tag] = { list = list, total = tonumber(total), time = GetTime() }
	askingSince[tag], lastAsk[tag] = nil, nil
	ns.Signal("MEMBERS_CHANGED", tag)
end

ns.handlers.F = function(body, _, key)
	local tag, part, parts, ranks, records = strmatch(body, "^F|([^|]*)|(%d+)|(%d+)|([^|]*)|([^|]*)$")
	local link = ns.link
	if not tag or not link or not link.byTag[tag] or tag == ns.myTag then return end
	if ns.Roster.IsMember(tag, key) == false then return end
	part, parts, ranks = tonumber(part), tonumber(parts), split(ranks)
	local f = full[tag]
	if not f then
		f = { members = {}, got = 0 }
		full[tag] = f
	end
	-- Parçalar eldeki listenin üzerine yazılır; yenilenirken pencere boşalmaz.
	for rec in strgmatch(records, "[^,]+") do
		local name, level, class, rank = strmatch(rec, "^(.-)(%d%d)(%w)(%w)$")
		local k, shown = ns.NormalizeName(name)
		if k and ns.Roster.IsMember(tag, k) ~= false then
			rank = tonumber(rank, 36)
			f.members[k] = { key = k, full = shown, level = tonumber(level), class = tonumber(class, 36),
				rank = ranks[rank] or "", rankIndex = rank, zone = "", tag = tag, offline = true }
		end
	end
	f.got, f.parts = part, parts
	lastFullAsk[tag] = GetTime()
	if part == parts then f.time = GetTime() end
	ns.Signal("MEMBERS_CHANGED", tag)
end

local function pollFull(now)
	local ask
	for _, g in ipairs(ns.link.guilds) do
		local tag = g.tag
		local f = full[tag]
		if tag ~= ns.myTag and (not f or not f.time or now - f.time >= FULL_REFRESH)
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
		if wantFull then pollFull(now) end
	end
	-- Süresi dolan bilgi ve "bilgi alınamıyor" yazısı da güncellensin.
	ns.Signal("MEMBERS_CHANGED")
end

---------------------------------------------------------------------------
-- Dışarıya açık
---------------------------------------------------------------------------

-- Döndürür: { list, total, time } | nil, "waiting" ya da "none"
function Members.Get(tag)
	local d = data[tag]
	if d and (tag == ns.myTag or ns.testMode or GetTime() - d.time < EXPIRE_AFTER) then return d end
	local since = askingSince[tag]
	return nil, (since and GetTime() - since >= NO_ANSWER_AFTER) and "none" or "waiting"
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
	if not f then return {}, ns.testMode end
	local online, list = {}, {}
	for _, m in ipairs(d.list) do online[m.key] = true end
	for k, m in pairs(f.members) do
		if not online[k] and ns.Roster.IsMember(tag, k) ~= false then list[#list + 1] = m end
	end
	return list, f.time ~= nil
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
	wipe(full); wipe(lastFullAsk)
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
