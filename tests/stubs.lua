-- GuildCircle test ortamı: WoW API taklidi. CFG ve PY (Python köprüsü) önceden tanımlanır.
local CFG, PY = CFG, PY

strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strlower, strupper, strsub, strfind, strmatch = string.lower, string.upper, string.sub, string.find, string.match
format = string.format
tinsert, tremove = table.insert, table.remove
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
date = os.date
time = function() return math.floor(PY.now()) + 1700000000 end
GetTime = function() return PY.now() end
debugprofilestop = function() return os.clock() * 1000 end
bit = nil

Enum = { SendAddonMessageResult = { Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3,
	InvalidChatType = 4, NotInGroup = 5, TargetRequired = 6, InvalidChannel = 7, ChannelThrottle = 8,
	GeneralError = 9, NotInGuild = 10, AddOnMessageLockdown = 11, TargetOffline = 12 } }

UnitName = function() return CFG.name, CFG.surname end
UnitClass = function() return "Warrior", "WARRIOR", CFG.classID or 1 end
GetNormalizedRealmName = function() return CFG.realm end
IsInGuild = function() return CFG.guild ~= nil end
GetGuildInfo = function() return CFG.guild, "Rank", CFG.rank or 5 end
GetNumGuildMembers = function() return CFG.rosterLoaded and #CFG.roster or 0 end
GetGuildRosterInfo = function(i)
	local r = CFG.roster[i]
	return r[1], "Rank" .. (r[3] or 5), r[3] or 5, r[5] or 60, "Warrior", r[4] or "Zone", "gizli not", "gizli officer notu", r[2], 0, "WARRIOR"
end
C_GuildInfo = { GuildRoster = function() PY.after(0.3, "roster") end, IsGuildOfficer = function() return CFG.officer == true end }
ERR_FRIEND_OFFLINE_S = "%s has gone offline."

-- Zamanlayıcılar
TIMERS = {}
C_Timer = { After = function(d, fn) TIMERS[#TIMERS + 1] = { due = PY.now() + d, fn = fn } end }
function RunTimers()
	local now = PY.now()
	local i = 1
	while i <= #TIMERS do
		local t = TIMERS[i]
		if t.due <= now then
			table.remove(TIMERS, i)
			t.fn()
		else
			i = i + 1
		end
	end
end

-- Çerçeveler
FRAMES = {}
local Base = {}
local meta = { __index = function(t, k)
	local v = Base[k]
	if v ~= nil then return v end
	return function() end
end }
local function newObj()
	return setmetatable({ scripts = {}, events = {}, shown = true, lines = {} }, meta)
end
Base.SetScript = function(self, n, fn) self.scripts[n] = fn end
Base.HookScript = function(self, n, fn)
	local old = self.scripts[n]
	self.scripts[n] = function(...) if old then old(...) end fn(...) end
end
Base.GetScript = function(self, n) return self.scripts[n] end
Base.RegisterEvent = function(self, e) self.events[e] = true end
Base.Show = function(self)
	local was = self.shown
	self.shown = true
	if not was and self.scripts.OnShow then self.scripts.OnShow(self) end
end
Base.Hide = function(self)
	local was = self.shown
	self.shown = false
	if was and self.scripts.OnHide then self.scripts.OnHide(self) end
end
Base.IsShown = function(self) return self.shown end
Base.SetShown = function(self, v) if v then self:Show() else self:Hide() end end
Base.CreateFontString = function() return newObj() end
Base.CreateTexture = function() return newObj() end
Base.SetText = function(self, t) self.text = t end
Base.GetText = function(self) return rawget(self, "text") end
Base.AddMessage = function(self, m, r, g, b)
	local lines = self.lines
	lines[#lines + 1] = m
	self.lastColor = { r, g, b }
	local max = rawget(self, "maxLines")
	if max and #lines > max then table.remove(lines, 1) end
end
Base.SetMaxLines = function(self, n) self.maxLines = n end
Base.Clear = function(self) self.lines = {} end
Base.GetID = function(self) return rawget(self, "id") or 1 end
Base.GetSize = function() return 400, 200 end
Base.GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end
Base.SetChecked = function(self, v) self.checked = v end
Base.GetChecked = function(self) return rawget(self, "checked") end
Base.HasFocus = function(self) return rawget(self, "focus") == true end
Base.SetFocus = function(self) self.focus = true end
Base.ClearFocus = function(self) self.focus = false end
Base.HighlightText = function(self) self.highlighted = true end
Base.GetFont = function(self) return rawget(self, "fontPath"), rawget(self, "fontSize") end
Base.SetFont = function(self, p, s) self.fontPath, self.fontSize = p, s end
Base.GetFontString = function(self)
	local fs = rawget(self, "fs")
	if not fs then fs = newObj(); self.fs = fs end
	return fs
end
Base.SetSpacing = function(self, n) self.spacing = n end
Base.GetSpacing = function(self) return rawget(self, "spacing") or 0 end
Base.RemoveChannel = function(self, n) self.removed = (rawget(self, "removed") or 0) + 1 end

function CreateFrame(kind, name, parent, template)
	local o = newObj()
	o.kind = kind
	FRAMES[#FRAMES + 1] = o
	if name then _G[name] = o end
	return o
end

function Fire(e, ...)
	for i = 1, #FRAMES do
		local f = FRAMES[i]
		if f.events[e] and f.scripts.OnEvent then f.scripts.OnEvent(f, e, ...) end
	end
end

function RunOnUpdate(elapsed)
	for i = 1, #FRAMES do
		local f = FRAMES[i]
		if f.scripts.OnUpdate then f.scripts.OnUpdate(f, elapsed) end
	end
end

function CountOnUpdate()
	local n = 0
	for i = 1, #FRAMES do if FRAMES[i].scripts.OnUpdate then n = n + 1 end end
	return n
end

UIParent = newObj()
GetLocale = function() return CFG.locale or "enUS" end
ReloadUI = function() RELOADED = true end
Minimap = newObj()
GetCursorPosition = function() return 0, 0 end
GameTooltip = newObj()
GameTooltip_Hide = function() end
ColorPickerFrame = newObj()
ColorPickerFrame.SetupColorPickerAndShow = function(self, info) self.info = info end
ColorPickerFrame.GetColorRGB = function(self) return PICK_R, PICK_G, PICK_B end
ChatFontNormal = {}
UISpecialFrames = {}
StaticPopupDialogs = {}
StaticPopup_Show = function(n) StaticPopupDialogs[n].OnAccept() end
SlashCmdList = {}
IsShiftKeyDown = function() return false end
SetItemRef = function(link, text, button, frame) LAST_ITEMREF = { link = link, frame = frame } end
HOOKS = {}
hooksecurefunc = function(a, b, c)
	if type(a) == "string" then HOOKS[a] = HOOKS[a] or {}; table.insert(HOOKS[a], b); return end
	local orig = a[b]
	a[b] = function(...) local r = { orig(...) }; c(...); return unpack(r) end
end
CALLBACKS = {}
EventRegistry = {
	RegisterCallback = function(self, e, fn, owner)
		CALLBACKS[e] = CALLBACKS[e] or {}
		table.insert(CALLBACKS[e], { fn, owner })
	end,
	TriggerEvent = function(self, e, ...)
		for _, cb in ipairs(CALLBACKS[e] or {}) do cb[1](cb[2], ...) end
	end,
}
-- Blizzard sohbet kutusu taklidi
function MakeEditBox(name)
	local eb = CreateFrame("EditBox", name)
	eb.chatType, eb.sticky, eb.history = "SAY", "SAY", {}
	eb.GetName = function(self) return name end
	eb.GetChatType = function(self) return self.chatType end
	eb.GetStickyType = function(self) return self.sticky end
	eb.UpdateHeader = function(self) _G[name .. "Header"].text = "Say:" end
	eb.AddHistoryLine = function(self, t) table.insert(self.history, t) end
	_G[name .. "Header"] = newObj()
	return eb
end
FCF_Close = function(frame, fallback)
	local f = fallback or frame
	for i = 1, 10 do if _G["ChatFrame" .. i] == f then CHATNAMES[i] = "" end end
	for _, h in ipairs(HOOKS.FCF_Close or {}) do h(frame, fallback) end
end

NUM_CHAT_WINDOWS = 3
CHATNAMES = { "General", "Combat Log", "" }
for i = 1, NUM_CHAT_WINDOWS do
	local cf = newObj()
	cf.id = i
	_G["ChatFrame" .. i] = cf
end
DEFAULT_CHAT_FRAME = ChatFrame1
for i = 1, 10 do if _G["ChatFrame" .. i] then _G["ChatFrame" .. i].isDocked = true end end
GENERAL_CHAT_DOCK = {}
DOCK_SELECTED = ChatFrame1
-- Dock'ta yalnız seçili pencere görünür; görünür olunca parlaması durur (FloatingChatFrame.xml OnShow).
FLASHING = {}
FCF_StartAlertFlash = function(f) FLASHING[f] = true end
FCF_SelectDockFrame = function(f)
	DOCK_SELECTED = f
	for i = 1, NUM_CHAT_WINDOWS do _G["ChatFrame" .. i].shown = _G["ChatFrame" .. i] == f end
	FLASHING[f] = nil
end
FCF_SelectDockFrame(ChatFrame1)
FCFDock_GetSelectedWindow = function() return DOCK_SELECTED end
-- sekmeye fareyle tıklama: ikisini de günceller
function ClickTab(f) SELECTED_CHAT_FRAME = f; FCF_SelectDockFrame(f) end
ChatFrame1.fontPath, ChatFrame1.fontSize = "Interface\\AddOns\\Ellesmere\\Expressway.ttf", 14
GetChatWindowInfo = function(i)
	local n = CHATNAMES[i]
	return n, 14, 0, 0, 0, 1, n ~= "", false, n ~= ""
end
FCF_OpenNewWindow = function(name)
	CHATNAMES[3] = name
	OPENED_WINDOWS = (OPENED_WINDOWS or 0) + 1
	return ChatFrame3, 3
end

ELLESMERE = false
C_AddOns = {
	IsAddOnLoaded = function(n) return ELLESMERE and n == "EllesmereUIChat" end,
	GetAddOnMetadata = function(n, field)
		if n == "GuildCircle" then return ({ Version = "1.2.3", Author = "RuiDev (Rui Drui)" })[field] end
	end,
}
for i = 1, NUM_CHAT_WINDOWS do _G["ChatFrame" .. i .. "Tab"] = newObj() end

FILTERS = {}
ChatFrameUtil = {
	AddMessageEventFilter = function(e, fn)
		FILTERS[e] = FILTERS[e] or {}
		table.insert(FILTERS[e], fn)
	end,
	GetTimestampFormat = function() return CFG.ts end,
	OpenChat = function(t) OPENED_CHAT = t end,
	InsertLink = function() end,
}
TimeUtil = { BetterDate = function(f, t) return os.date(f, t) end }
C_FriendList = { IsIgnored = function(n) return CFG.ignored ~= nil and CFG.ignored[n] == true end }
GetClassInfo = function(id) return "Warrior", "WARRIOR", id end
C_ClassColor = { GetClassColor = function() return { r = 1, g = 0.5, b = 0.25, GenerateHexColor = function() return "ffff8040" end } end }
Settings = {
	RegisterCanvasLayoutCategory = function() return { GetID = function() return 1 end } end,
	RegisterAddOnCategory = function() end,
	OpenToCategory = function() end,
}

-- Kanal ve addon mesajları Python ağına gider
JoinTemporaryChannel = function(name, pwd) PY.join(name, pwd) end
LeaveChannelByName = function(name) PY.leave(name) end
GetChannelName = function(name) local n = PY.chan(name) return n, n > 0 and (n .. ". " .. name) or nil end
C_ChatInfo = {
	RegisterAddonMessagePrefix = function() return 0 end,
	SendAddonMessage = function(p, m, t, target) return PY.send(p, m, t, target) end,
}

-- Addonu yükle
function LoadAddon(dir, files)
	NS = {}
	for _, f in ipairs(files) do
		local chunk = assert(loadfile(dir .. "/" .. f))
		chunk("GuildCircle", NS)
	end
end
