-- Küçük durum kutusu: hangi ortak sohbete bağlı olduğunu gösterir. Tık: GuildCircle penceresi,
-- sağ tık: sohbet, sürükle: taşı. Ayarlardan kapatılabilir.
local _, ns = ...
local L = ns.L

local Mini = {}
ns.Mini = Mini

local H, PADX = 22, 8
local box

local function savePosition()
	local point, _, relPoint, x, y = box:GetPoint(1)
	ns.db.mini.point = { point, relPoint, x, y }
end

-- Tooltip satırları sohbet fontuyla; kapanınca eski fontlar geri.
local saved = {}
local function tooltipFont(apply)
	for i = 1, 4 do
		local fs = _G["GameTooltipTextLeft" .. i]
		if fs then
			if apply then
				saved[i] = { fs:GetFont() }
				ns.ApplyChatFont(fs, i == 1 and 13 or 12)
			elseif saved[i] and saved[i][1] then
				fs:SetFont(saved[i][1], saved[i][2], saved[i][3])
				saved[i] = nil
			end
		end
	end
end

local function create()
	local T = ns.Main.THEME
	local b = CreateFrame("Button", "GuildCircleMini", UIParent)
	b:SetHeight(H)
	b:SetFrameStrata("MEDIUM")
	b:SetClampedToScreen(true)
	b:SetMovable(true)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	local p = ns.db.mini.point
	if p then
		b:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		b:SetPoint("TOP", UIParent, "TOP", 0, -120)
	end

	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetColorTexture(unpack(T.bg))
	ns.Main.Edges(b, unpack(T.edge))
	local mark = b:CreateTexture(nil, "ARTWORK")
	mark:SetSize(3, 12)
	mark:SetPoint("LEFT", 6, 0)
	mark:SetColorTexture(unpack(T.accent))
	b.mark = mark

	local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetPoint("LEFT", mark, "RIGHT", 6, 0)
	text:SetJustifyH("LEFT")
	b.text = text

	b:SetScript("OnClick", function(_, mouse)
		if mouse == "RightButton" and ns.link then
			ns.Main.OpenChat()
		else
			ns.Main.Toggle()
		end
	end)
	b:SetScript("OnDragStart", function(self) self:StartMoving() end)
	b:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	b:SetScript("OnEnter", function(self)
		bg:SetColorTexture(T.header[1], T.header[2], T.header[3], 1)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(L.ADDON)
		if ns.link then GameTooltip:AddLine(ns.Link.Describe(ns.link), 1, 1, 1, true) end
		GameTooltip:AddLine(L.MINI_TIP_LEFT, 0.8, 0.8, 0.8)
		if ns.link then GameTooltip:AddLine(L.MINI_TIP_RIGHT, 0.8, 0.8, 0.8) end
		GameTooltip:AddLine(L.MINI_TIP_DRAG, 0.8, 0.8, 0.8)
		tooltipFont(true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function()
		bg:SetColorTexture(unpack(T.bg))
		GameTooltip:Hide()
		tooltipFont(false)
	end)
	box = b
end

-- Bağlı guildlerin etiketleri: "CS · DR"
local function tagList(link)
	local tags = {}
	for i, g in ipairs(link.guilds) do tags[i] = ns.Link.Paint(g, g.tag) end
	return table.concat(tags, " · ")
end

function Mini.Refresh()
	if not box or not box:IsShown() then return end
	ns.ApplyChatFont(box.text, 12)
	local link = ns.link
	local str
	if not link then
		str = "|cff99928a" .. L.MINI_NONE .. "|r"
	elseif ns.testMode then
		str = "|cffffd24a" .. L.STATUS_TESTMODE .. "|r"
	elseif ns.transport and ns.transport:IsReady() then
		str = "|cff59d07a" .. L.MINI_LINKED .. "|r  " .. tagList(link)
	else
		str = "|cffffd24a" .. L.MINI_CONNECTING .. "|r  " .. tagList(link)
	end
	box.text:SetText(str)
	box:SetWidth(math.floor((box.text:GetStringWidth() or 120) + 6 + 3 + 6 + PADX + 0.5))
end

function Mini.Update()
	if not ns.db.mini.shown then
		if box then box:Hide() end
		return
	end
	if not box then create() end
	box:Show()
	Mini.Refresh()
end

function Mini.SetShown(show)
	ns.db.mini.shown = show and true or false
	Mini.Update()
end

ns.On("PLAYER_LOGIN", function() Mini.Update() end)
ns.Listen("LINK_CHANGED", Mini.Refresh)
ns.Listen("TRANSPORT_READY", Mini.Refresh)
ns.Listen("MYTAG_CHANGED", Mini.Refresh)
