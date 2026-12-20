-- LoopbackTransport: ağa çıkmadan, gönderilen her yükü kendine geri verir (kanal yankısı gibi).
-- Tek başına arayüz ve performans testi için: /gb test on, /gb fake [metin], /gb fakeflood [adet].
local _, ns = ...
local L = ns.L

local format, random = string.format, math.random
local debugprofilestop = debugprofilestop

local Loop = {}
Loop.__index = Loop

function ns.NewLoopbackTransport()
	return ns.MakeTransport(setmetatable({ kind = "LOOPBACK" }, Loop))
end

function Loop:Start()
	self.stopped = false
	ns.Signal("TRANSPORT_READY", self)
end

function Loop:Stop()
	self.stopped = true
	self.queue:Clear()
end

function Loop:IsReady() return not self.stopped end

function Loop:RawSend(prefix, payload)
	ns.OnPayload(prefix, payload, ns.myFull or ns.myKey or "?")
	return 0
end

---------------------------------------------------------------------------
-- Sahte mesajlar: "Test Guild" üyeleri adına doğrudan alma yoluna verilir (kuyruk ve ağ yok).
---------------------------------------------------------------------------

local FAKE_COUNT = 20
local fakeNames

function ns.FakeMemberNames()
	if not fakeNames then
		fakeNames = {}
		for i = 1, FAKE_COUNT do fakeNames[i] = format("Test%d Soyad", i) end
	end
	return fakeNames
end

local SAMPLES = {
	"Hello everyone!",
	"Anyone going to Stratholme tonight?",
	"Accent test: ğüşıöç İĞŞ éàñ",
	"|cff1eff00|Hitem:2589::::::::1:::::::|h[Linen Cloth]|h|r anyone?",
	"Fake texture test |TInterface\\Icons\\INV_Misc_QuestionMark:0|t should not show",
}

local function inject(_, sender, payload)
	ns.OnPayload(ns.PREFIX_CHAT, payload, sender)
end

local function fakeOne(text, i)
	local names = ns.FakeMemberNames()
	local sender = names[(i or random(1, FAKE_COUNT)) % FAKE_COUNT + 1]
	local body = format("M|%s|%s|%d|%s", ns.NextID(), ns.Link.TEST_TAG, random(1, 11), text)
	ns.ForEachFrame(body, 4, inject, nil, sender)
end

local function ensureTest()
	if not ns.testMode then ns.SetTestMode(true) end
end

function ns.Fake(text)
	ensureTest()
	if not text or text == "" then text = SAMPLES[random(1, #SAMPLES)] end
	fakeOne(text)
end

function ns.FakeFlood(n)
	ensureTest()
	n = n or 200
	if n < 1 then n = 1 elseif n > 5000 then n = 5000 end
	local long = string.rep("long message split test ", 12)
	local start = debugprofilestop()
	for i = 1, n do
		if i % 10 == 0 then
			fakeOne(long .. i, i)
		else
			fakeOne(SAMPLES[i % #SAMPLES + 1] .. " #" .. i, i)
		end
	end
	local ms = debugprofilestop() - start
	ns.Print(L.FLOOD_DONE, n, ms, ms / n)
end
