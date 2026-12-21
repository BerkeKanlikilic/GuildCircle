-- Pop-out modu: kendi penceremiz (ScrollingMessageFrame + EditBox). İlk açılışta oluşturulur; kapalıyken
-- hiçbir şey çizilmez, açılınca geçmiş halkasından yeniden doldurulur.
local _, ns = ...
local L = ns.L

local P = {}
ns.PopOut = P

local frame

local function savePosition()
	local db = ns.db.popout
	local point, _, relPoint, x, y = frame:GetPoint(1)
	db.point = { point, relPoint, x, y }
	db.w, db.h = frame:GetSize()
end

local function addLine(smf, e)
	smf:AddMessage(ns.Display.Format(e), ns.Display.Color(e))
end

local function applyLock()
	local locked = ns.db.popout.locked
	frame.grip:SetShown(not locked)
	local tex = locked and "Interface\\Buttons\\LockButton-Locked-Up" or "Interface\\Buttons\\LockButton-Unlocked-Up"
	frame.lock:SetNormalTexture(tex)
end

local function create()
	local db = ns.db.popout
	local f = CreateFrame("Frame", "GuildCirclePopOut", UIParent, "BackdropTemplate")
	f:Hide()
	f:SetSize(db.w or 440, db.h or 220)
	if db.point then
		f:SetPoint(db.point[1], UIParent, db.point[2], db.point[3], db.point[4])
	else
		f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 40, 300)
	end
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:SetResizable(true)
	if f.SetResizeBounds then f:SetResizeBounds(260, 120, 1400, 900) end
	f:EnableMouse(true)
	f:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		tile = true, tileSize = 16, edgeSize = 14,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	f:SetBackdropColor(0, 0, 0, 0.75)
	f:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)

	-- Başlık çubuğu (sürükleme)
	local bar = CreateFrame("Frame", nil, f)
	bar:SetPoint("TOPLEFT", 4, -4)
	bar:SetPoint("TOPRIGHT", -170, -4)
	bar:SetHeight(20)
	bar:EnableMouse(true)
	bar:RegisterForDrag("LeftButton")
	bar:SetScript("OnDragStart", function()
		if not ns.db.popout.locked then f:StartMoving() end
	end)
	bar:SetScript("OnDragStop", function()
		f:StopMovingOrSizing()
		savePosition()
	end)
	local title = bar:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	title:SetPoint("LEFT", 4, 0)
	title:SetText(L.POPOUT_TITLE)
	f.title = title

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetSize(22, 22)
	close:SetPoint("TOPRIGHT", -2, -1)
	close:SetScript("OnClick", function() P.Hide() end)

	local lock = CreateFrame("Button", nil, f)
	lock:SetSize(16, 16)
	lock:SetPoint("RIGHT", close, "LEFT", -6, 0)
	lock:SetScript("OnClick", function()
		ns.db.popout.locked = not ns.db.popout.locked
		applyLock()
	end)
	f.lock = lock

	local toTab = ns.Main.Button(f, L.TO_TAB, 100, function() ns.Display.SwitchTo("tab") end)
	toTab:SetHeight(18)
	toTab:SetPoint("RIGHT", lock, "LEFT", -10, 0)
	local tfs = toTab:GetFontString()
	ns.ApplyChatFont(tfs, 11)
	toTab:SetWidth(math.max(100, math.floor((tfs:GetStringWidth() or 0) + 20)))
	f.toTab = toTab

	-- Mesajlar
	local smf = CreateFrame("ScrollingMessageFrame", nil, f)
	smf:SetPoint("TOPLEFT", 8, -28)
	smf:SetPoint("BOTTOMRIGHT", -8, 34)
	smf:SetFontObject(ChatFontNormal)
	smf:SetJustifyH("LEFT")
	smf:SetFading(false)
	smf:SetMaxLines(ns.HISTORY_SIZE)
	smf:SetHyperlinksEnabled(true)
	-- Blizzard fısıltıyı verilen pencerenin sohbet kutusunda açar; bizim pencerede kutu yok, ana pencereyi ver.
	smf:SetScript("OnHyperlinkClick", function(_, link, text, button)
		SetItemRef(link, text, button, ns.Tab.GetFrame() or DEFAULT_CHAT_FRAME)
	end)
	smf:EnableMouseWheel(true)
	smf:SetScript("OnMouseWheel", function(self, delta)
		if IsShiftKeyDown() then
			if delta > 0 then self:ScrollToTop() else self:ScrollToBottom() end
		elseif delta > 0 then
			self:ScrollUp()
		else
			self:ScrollDown()
		end
	end)
	f.smf = smf

	-- Yazma kutusu
	local eb = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	eb:SetPoint("BOTTOMLEFT", 14, 8)
	eb:SetPoint("BOTTOMRIGHT", -26, 8)
	eb:SetHeight(20)
	eb:SetAutoFocus(false)
	eb:SetMaxLetters(ns.MAX_TEXT)
	eb:SetFontObject(ChatFontNormal)
	eb:SetScript("OnEnterPressed", function(self)
		local text = self:GetText()
		if not text or text:match("^%s*$") then
			self:ClearFocus()
			return
		end
		if ns.SendChat(text) then
			self:AddHistoryLine(text)
			self:SetText("")
		end
	end)
	eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	f.edit = eb

	-- Boyutlandırma tutamacı
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -3, 3)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function()
		if not ns.db.popout.locked then f:StartSizing("BOTTOMRIGHT") end
	end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
		savePosition()
	end)
	f.grip = grip

	f:SetScript("OnShow", function() P.Refresh() end)

	-- Shift+tık ile item linki: bizim kutu odaktayken oraya eklensin.
	local function onInsertLink(text)
		if text and eb:HasFocus() then eb:Insert(text) end
	end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		hooksecurefunc(ChatFrameUtil, "InsertLink", onInsertLink)
	elseif ChatEdit_InsertLink then
		hooksecurefunc("ChatEdit_InsertLink", onInsertLink)
	end

	frame = f
	applyLock()
end

function P.IsShown()
	return frame ~= nil and frame:IsShown()
end

function P.Add(e)
	if frame and frame:IsShown() then addLine(frame.smf, e) end
end

local function applyFonts()
	ns.ApplyChatFont(frame.smf)
	ns.Display.ApplySpacing(frame.smf)
	ns.ApplyChatFont(frame.edit)
	ns.ApplyChatFont(frame.title, 12)
end

function P.Refresh()
	if not frame or not frame:IsShown() then return end
	-- Sohbet fontu başka bir addon tarafından sonradan değişebilir: her açılışta yeniden al.
	applyFonts()
	frame.smf:Clear()
	ns.HistoryIterate(addLine, frame.smf)
end

function P.Show()
	if not frame then create() end
	ns.db.popout.shown = true
	frame:Show()
end

function P.Hide()
	ns.db.popout.shown = false
	if frame then frame:Hide() end
end

function P.Toggle()
	if P.IsShown() then P.Hide() else P.Show() end
end

ns.Listen("SETTINGS_CHANGED", P.Refresh)
ns.Listen("HISTORY_CLEARED", P.Refresh)

-- Oyuna girişte: ayrı pencere modunda, açık bırakıldıysa ve bağlantı varsa göster.
ns.Listen("LINK_CHANGED", function(link)
	if link and ns.db.mode == "popout" and ns.db.popout.shown and not P.IsShown() then P.Show() end
end)
