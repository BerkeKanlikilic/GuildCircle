-- Minimap düğmesi (kütüphanesiz): sol tık sohbet, sağ tık GuildCircle penceresi, Shift+tık üyeler; sürüklenerek
-- minimap çevresinde taşınır. Ayarlardan gizlenebilir.
local _, ns = ...
local L = ns.L

local MM = {}
ns.MinimapButton = MM

local button
local ICON = "Interface\\AddOns\\GuildCircle\\Media\\icon"

local function place()
	local angle = math.rad(ns.db.minimap.angle or 200)
	local r = (Minimap:GetWidth() or 140) / 2 + 6
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

-- Sürüklerken imlece göre açı (OnUpdate yalnız sürükleme süresince bağlı).
local function dragUpdate()
	local mx, my = Minimap:GetCenter()
	local cx, cy = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	ns.db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
	place()
end

-- İpucu satırları da sohbet fontuyla; ipucu kapanınca eski fontlar geri konur.
local saved = {}
local function tooltipFont(apply)
	for i = 1, 4 do
		local fs = _G["GameTooltipTextLeft" .. i]
		if fs then
			if apply then
				saved[i] = { fs:GetFont() }
				ns.ApplyChatFont(fs, i == 1 and 14 or 12)
			elseif saved[i] and saved[i][1] then
				fs:SetFont(saved[i][1], saved[i][2], saved[i][3])
				saved[i] = nil
			end
		end
	end
end
MM.TooltipFont = tooltipFont

local function create()
	local b = CreateFrame("Button", "GuildCircleMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(20, 20)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetPoint("TOPLEFT", 7, -5)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetTexture(ICON)
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetPoint("TOPLEFT")

	b:SetScript("OnClick", function(_, mouse)
		if ns.link and IsShiftKeyDown() then
			ns.RosterWindow.Toggle()
		elseif mouse == "RightButton" then
			ns.Main.Toggle()
		elseif ns.link then
			if ns.db.mode == "popout" then ns.PopOut.Toggle() else ns.Main.OpenChat() end
		else
			ns.Main.Show()
		end
	end)
	b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragUpdate) end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine(L.ADDON)
		GameTooltip:AddLine(L.MINIMAP_TIP_LEFT, 1, 1, 1)
		GameTooltip:AddLine(L.MINIMAP_TIP_RIGHT, 1, 1, 1)
		if ns.link then GameTooltip:AddLine(L.MINIMAP_TIP_SHIFT, 1, 1, 1) end
		tooltipFont(true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function()
		GameTooltip:Hide()
		tooltipFont(false)
	end)
	button = b
end

function MM.Update()
	if ns.db.minimap.hide then
		if button then button:Hide() end
		return
	end
	if not button then create() end
	place()
	button:Show()
end

function MM.SetShown(show)
	ns.db.minimap.hide = not show
	MM.Update()
end

ns.On("PLAYER_LOGIN", function() MM.Update() end)
