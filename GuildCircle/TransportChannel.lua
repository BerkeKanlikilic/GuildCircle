-- ChannelTransport: şifreli, gizli bir özel sohbet kanalı üzerinden CHANNEL addon mesajları.
-- FAZ 0 bulguları: JoinTemporaryChannel çalışıyor, katılımda YOU_CHANGED bildirimi geliyor, gönderen
-- kendi mesajını CHAT_MSG_ADDON ile geri alıyor, prefix başına 10 mesaj sonra AddonMessageThrottle.
local _, ns = ...
local L = ns.L

local GetChannelName = GetChannelName
local strlower, strmatch = string.lower, string.match
local C_ChatInfo, C_Timer = C_ChatInfo, C_Timer

local JOIN_CHECK_DELAY = 10

local Channel = {}
Channel.__index = Channel

function ns.NewChannelTransport(name, password)
	local t = setmetatable({ kind = "CHANNEL", echoes = true, name = name, lname = strlower(name), password = password or "" }, Channel)
	return ns.MakeTransport(t)
end

-- Kanalı bütün sohbet pencerelerinden kaldırır (Forever'da ChatFrame:RemoveChannel metodu var).
function Channel:Hide()
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		local cf = _G["ChatFrame" .. i]
		if cf then
			if cf.RemoveChannel then
				cf:RemoveChannel(self.name)
			elseif ChatFrame_RemoveChannel then
				ChatFrame_RemoveChannel(cf, self.name)
			end
		end
	end
end

function Channel:Join()
	local join = JoinTemporaryChannel or JoinChannelByName or JoinPermanentChannel
	if not join then return end
	ns.Print(L.JOINING)
	local frameID = DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME:GetID() or 1
	join(self.name, self.password, frameID)
	local token = {}
	self.joinToken = token
	C_Timer.After(JOIN_CHECK_DELAY, function()
		if self.joinToken ~= token or self.stopped then return end
		if self:IsReady() then
			self:OnJoined()
		else
			ns.Print(L.JOIN_TIMEOUT)
		end
	end)
end

function Channel:Start()
	self.stopped = false
	if self:IsReady() then
		-- /reload sonrası kanal zaten açık.
		self:OnJoined()
	else
		self:Join()
	end
end

function Channel:Stop()
	self.stopped = true
	self.joinToken = nil
	self.queue:Clear()
	if GetChannelName(self.name) > 0 then
		LeaveChannelByName(self.name)
	end
end

function Channel:OnJoined()
	self:Hide()
	if self.announced then return end
	self.announced = true
	ns.Print(L.JOINED, self:ChannelNumber())
	ns.Signal("TRANSPORT_READY", self)
	-- Kuyrukta bekleyen varsa hemen dene.
	self.queue:Pump(GetTime())
end

function Channel:OnChannelNotice(notice)
	if notice == "YOU_JOINED" or notice == "YOU_CHANGED" then
		self:OnJoined()
	elseif notice == "YOU_LEFT" then
		self.announced = false
	elseif notice == "WRONG_PASSWORD" or notice == "BANNED" or notice == "INVALID_NAME" then
		if not self.reportedFailure then
			self.reportedFailure = true
			ns.Print(L.JOIN_FAILED, notice)
		end
	end
end

function Channel:ChannelNumber()
	return (GetChannelName(self.name)) or 0
end

function Channel:IsReady()
	return not self.stopped and self:ChannelNumber() > 0
end

function Channel:RawSend(prefix, payload)
	local id = self:ChannelNumber()
	if id == 0 then return 7 end -- InvalidChannel
	return C_ChatInfo.SendAddonMessage(prefix, payload, "CHANNEL", id)
end

function Channel:OnAddonMessage(prefix, text, chatType, sender, _, localID, channelName)
	if chatType ~= "CHANNEL" then return end
	local ours = false
	if type(channelName) == "string" and not ns.IsSecret(channelName) then
		local lower = strlower(channelName)
		ours = lower == self.lname or (strmatch(lower, "^%d+%.%s*(.+)$") == self.lname)
	end
	if not ours and localID and localID ~= 0 then
		ours = localID == self:ChannelNumber()
	end
	if ours then
		self.queue:Echo(prefix, text)
		ns.OnPayload(prefix, text, sender)
	end
end
