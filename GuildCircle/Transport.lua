-- Transport: taşıma arayüzü ve ortak gönderim kuyruğu.
--
-- Her taşıma şu arayüzü sağlar (Core yalnız bunları kullanır; WHISPER köprüsü de aynısını uygular):
--   t.kind                      "CHANNEL", "LOOPBACK", ...
--   t:Start() / t:Stop()
--   t:Send(prefix, payload)     yük (<= 255 bayt) kuyruğa girer, sırası gelince gönderilir
--   t:IsReady()                 gönderebilir durumda mı
--   t:QueueLength(), t:LastResult(), t:ChannelNumber()
--   t:RawSend(prefix, payload)  tek bir yükü gerçekten gönderir, Enum.SendAddonMessageResult döndürür
-- Gelen yükler ns.OnPayload(prefix, payload, sender) ile Core'a verilir.
--
-- Kuyruk: prefix başına token bucket (10 kapasite, saniyede 1 yenilenir). Sunucu kısıtlama ya da
-- kilit döndürürse yük kuyrukta kalır, artan bekleme ile yeniden denenir; asla düşürülmez.
-- OnUpdate yalnız kuyrukta yük varken bağlıdır.
--
-- Sohbet önceliklidir. API'nin "gönderildi" demesi mesajın ulaştığı anlamına gelmez: sunucu fazlasını kendi
-- sırasında bekletir ve arkasına yazılan sohbet de gecikir. Bu yüzden arka plan eşitlemesi (PREFIX_SYNC),
-- kendi yankısını veren taşımalarda (t.echoes) önceki mesaj kanaldan geri gelmeden yenisini göndermez.
local _, ns = ...
local L = ns.L

local GetTime = GetTime
local min = math.min
local type, setmetatable, pairs = type, setmetatable, pairs

local BUCKET_CAPACITY = 10
local REFILL_PER_SEC = 1
local PUMP_INTERVAL = 0.1
local LONG_QUEUE = 30
local MAX_BACKOFF = 15
local CHAT_MAX_BACKOFF = 2   -- sohbet uzun beklemesin
local ECHO_TIMEOUT = 20      -- yankı kaybolursa bu kadar sonra devam et
local SLOW_ECHO = 1.5        -- yankı bundan geç geldiyse sunucu zorlanıyor: eşitleme o sürenin yarısı kadar ara verir
local MAX_REST = 10

local R = Enum and Enum.SendAddonMessageResult or {}
local SUCCESS = R.Success or 0

-- Geçici hatalar: kuyrukta tut, sonra tekrar dene.
local RETRY = {
	[R.AddonMessageThrottle or 3] = true,
	[R.ChannelThrottle or 8] = true,
	[R.AddOnMessageLockdown or 11] = true,
	[R.InvalidChannel or 7] = true,   -- kanala henüz katılmadık / yeniden katılıyoruz
	[R.GeneralError or 9] = true,
	[R.TargetOffline or 12] = true,
	[R.NotInGuild or 10] = true,
}

local Queue = {}
Queue.__index = Queue

local function newLane(prefix, now)
	return {
		prefix = prefix,
		payloads = {}, targets = {},
		head = 1, tail = 0,
		tokens = BUCKET_CAPACITY, stamp = now,
		nextTry = 0, backoff = 0,
		pushed = 0, done = 0,          -- toplam sayılar (Mark / Passed)
		flying = nil, flyingSince = 0, -- yankısı beklenen son yük
	}
end

-- Tek bir gönderim çerçevesi; aynı anda yalnız etkin taşımanın kuyruğu kullanır.
local sharedFrame

function ns.NewSendQueue(owner)
	local q = setmetatable({ owner = owner, lanes = {}, count = 0, warned = false, lastResult = nil, elapsed = 0 }, Queue)
	sharedFrame = sharedFrame or CreateFrame("Frame")
	q.frame = sharedFrame
	q.onUpdate = function(_, elapsed)
		q.elapsed = q.elapsed + elapsed
		if q.elapsed < PUMP_INTERVAL then return end
		q.elapsed = 0
		q:Pump(GetTime())
	end
	return q
end

function Queue:Push(prefix, payload, target)
	local now = GetTime()
	local lane = self.lanes[prefix]
	if not lane then
		lane = newLane(prefix, now)
		self.lanes[prefix] = lane
	end
	local tail = lane.tail + 1
	lane.tail = tail
	lane.payloads[tail] = payload
	lane.targets[tail] = target or false
	lane.pushed = lane.pushed + 1
	self.count = self.count + 1
	-- Uyarı yalnız kullanıcının kendi mesajları için: arka plandaki liste eşitlemesi sessiz kalır.
	if prefix == ns.PREFIX_CHAT and tail - lane.head + 1 > LONG_QUEUE and not self.warned then
		self.warned = true
		ns.Print(L.QUEUE_LONG, self.count)
	end
	-- Hemen bir kez dene; kalan olursa OnUpdate devralır.
	self:Pump(now)
end

local function refill(lane, now)
	local t = lane.tokens + (now - lane.stamp) * REFILL_PER_SEC
	lane.tokens = t > BUCKET_CAPACITY and BUCKET_CAPACITY or t
	lane.stamp = now
end

local function inFlight(lane, now)
	return lane ~= nil and lane.flying ~= nil and now - lane.flyingSince < ECHO_TIMEOUT
end

-- Eşitleme şimdi gönderebilir mi: sırada ya da yolda sohbet yok, önceki eşitleme mesajı da ulaştı.
function Queue:SyncMayGo(now)
	if not self.owner.echoes then return true end
	local chat = self.lanes[ns.PREFIX_CHAT]
	if chat and (chat.head <= chat.tail or inFlight(chat, now)) then return false end
	return not inFlight(self.lanes[ns.PREFIX_SYNC], now)
end

-- Kendi mesajımız kanaldan geri geldi.
function Queue:Echo(prefix, payload)
	local lane = self.lanes[prefix]
	if not lane or lane.flying ~= payload then return end
	local now = GetTime()
	local took = now - lane.flyingSince
	lane.flying = nil
	if took > SLOW_ECHO then
		local sync = self.lanes[ns.PREFIX_SYNC]
		if sync then sync.nextTry = math.max(sync.nextTry, now + min(took * 0.5, MAX_REST)) end
	end
end

-- Mark: şu ana kadar sıraya girenler. Passed: o ana kadarkilerin hepsi gönderildi mi.
function Queue:Mark(prefix)
	local lane = self.lanes[prefix]
	return lane and lane.pushed or 0
end

function Queue:Passed(prefix, mark)
	local lane = self.lanes[prefix]
	return not lane or lane.done >= mark
end

function Queue:Pump(now)
	local owner = self.owner
	for _, lane in pairs(self.lanes) do
		local sync = lane.prefix == ns.PREFIX_SYNC
		if lane.head <= lane.tail and now >= lane.nextTry then
			refill(lane, now)
			while lane.head <= lane.tail and lane.tokens >= 1 and (not sync or self:SyncMayGo(now)) do
				if not owner:IsReady() then
					lane.nextTry = now + 2
					break
				end
				local h = lane.head
				local target = lane.targets[h]
				local payload = lane.payloads[h]
				local r = owner:RawSend(lane.prefix, payload, target or nil)
				if r == true or r == nil then r = SUCCESS end
				self.lastResult = r
				if r == SUCCESS or not RETRY[r] then
					-- Başarılı ya da kalıcı hata (ör. geçersiz yük): sıradan çıkar.
					lane.payloads[h], lane.targets[h] = nil, nil
					lane.head = h + 1
					lane.done = lane.done + 1
					if owner.echoes and r == SUCCESS then lane.flying, lane.flyingSince = payload, now end
					self.count = self.count - 1
					lane.tokens = lane.tokens - 1
					lane.backoff = 0
				else
					-- Sunucu kısıtladı ya da kilitli (savaş/instance): sessizce bekle, sonra tekrar dene.
					lane.tokens = 0
					lane.backoff = lane.backoff > 0 and min(lane.backoff * 2, sync and MAX_BACKOFF or CHAT_MAX_BACKOFF) or 1
					lane.nextTry = now + lane.backoff
					break
				end
			end
			if lane.head > lane.tail then
				lane.head, lane.tail = 1, 0
			end
		end
	end
	local chat = self.lanes[ns.PREFIX_CHAT]
	if not chat or chat.head > chat.tail then self.warned = false end
	if self.count > 0 then
		if not self.active then
			self.active = true
			self.frame:SetScript("OnUpdate", self.onUpdate)
		end
	else
		if self.active then
			self.active = false
			self.frame:SetScript("OnUpdate", nil)
		end
	end
end

function Queue:Clear()
	for _, lane in pairs(self.lanes) do
		for i = lane.head, lane.tail do lane.payloads[i], lane.targets[i] = nil, nil end
		lane.head, lane.tail = 1, 0
		lane.done, lane.flying = lane.pushed, nil
	end
	self.count = 0
	self:Pump(GetTime())
end

-- Taşımalar için ortak metotlar (mixin).
ns.TransportBase = {
	Send = function(self, prefix, payload) self.queue:Push(prefix, payload) end,
	Mark = function(self, prefix) return self.queue:Mark(prefix) end,
	Passed = function(self, prefix, mark) return self.queue:Passed(prefix, mark) end,
	QueueLength = function(self) return self.queue.count end,
	LastResult = function(self) return self.queue.lastResult end,
	ChannelNumber = function() return 0 end,
}

function ns.MakeTransport(obj)
	for k, v in pairs(ns.TransportBase) do
		if obj[k] == nil then obj[k] = v end
	end
	obj.queue = ns.NewSendQueue(obj)
	return obj
end
