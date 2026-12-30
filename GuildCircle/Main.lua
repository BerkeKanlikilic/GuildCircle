-- Main: tek, sade GuildCircle penceresi (LayerSwap tarzı düz panel). Görünümler:
--   welcome  ilk açılış: ne işe yarar, 3 adım, "Bağlantı kur" / "Anahtarım var"
--   create   kendi guildin + bağlanacak guildler, "Anahtarı oluştur"
--   join     anahtarı yapıştır, "Katıl"
--   linked   durum, anahtar ve "Kopyala", "Sohbeti aç"
--   leave    çıkış onayı
-- Pencere ilk ihtiyaçta oluşturulur. Bütün yazılar sohbet fontunu kullanır (Türkçe harfler için).
local _, ns = ...
local L = ns.L

local M = {}
ns.Main = M

local WIDTH, PAD, GAP = 310, 14, 8
local INNER = WIDTH - PAD * 2
local MAX_OTHER_GUILDS = 9
local ROW_H, BTN_H = 22, 24

local panel
local views = {}
M._views = views -- test ortamı için
local current

---------------------------------------------------------------------------
-- Yapı taşları
---------------------------------------------------------------------------

local function label(parent, size, r, g, b)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	ns.ApplyChatFont(fs, size or 12)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	fs:SetWordWrap(true)
	fs:SetWidth(INNER)
	if r then fs:SetTextColor(r, g, b) end
	return fs
end

-- Düz düğme. kind: "primary" (dolu altın), nil (koyu, ince kenar), "danger" (koyu, kırmızı yazı).
local THEME = {
	bg = { 0.075, 0.07, 0.065, 0.96 },
	header = { 0.11, 0.095, 0.075, 1 },
	accent = { 0.85, 0.63, 0.24 },
	edge = { 0.24, 0.21, 0.17, 1 },
	muted = { 0.60, 0.57, 0.52 },
}
M.THEME = THEME

local edgeLines = setmetatable({}, { __mode = "k" })
local function edges(f, r, g, b, a)
	local lines = edgeLines[f]
	if not lines then
		lines = {}
		edgeLines[f] = lines
		for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
			{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
			local line = f:CreateTexture(nil, "BORDER")
			line:SetPoint(side[1], f, side[1], 0, 0)
			line:SetPoint(side[2], f, side[2], 0, 0)
			lines[i] = line
		end
	end
	for i, line in ipairs(lines) do
		-- Arayüz ölçeği küçükken 1 birim bir ekran pikselinden ince kalır ve çizgi yerine göre kaybolur:
		-- PixelUtil kalınlığı tam piksele yuvarlar (en az 1).
		if i <= 2 then
			if PixelUtil then PixelUtil.SetHeight(line, 1, 1) else line:SetHeight(1) end
		else
			if PixelUtil then PixelUtil.SetWidth(line, 1, 1) else line:SetWidth(1) end
		end
		line:SetColorTexture(r, g, b, a)
	end
end

local BUTTON_STYLES = {
	primary = { bg = { 0.62, 0.43, 0.14 }, hover = { 0.74, 0.53, 0.19 }, edge = { 0.90, 0.70, 0.32 }, text = { 1, 0.96, 0.86 } },
	normal = { bg = { 0.13, 0.12, 0.105 }, hover = { 0.19, 0.17, 0.145 }, edge = { 0.30, 0.27, 0.22 }, text = { 0.92, 0.89, 0.83 } },
	danger = { bg = { 0.13, 0.12, 0.105 }, hover = { 0.22, 0.11, 0.10 }, edge = { 0.30, 0.27, 0.22 }, text = { 1, 0.45, 0.40 } },
}

local function button(parent, text, width, onClick, kind)
	local st = BUTTON_STYLES[kind or "normal"]
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width or INNER, BTN_H)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetColorTexture(st.bg[1], st.bg[2], st.bg[3], 1)
	edges(b, st.edge[1], st.edge[2], st.edge[3], 1)
	local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("CENTER", 0, 0)
	b:SetFontString(fs)
	ns.ApplyChatFont(fs, 12)
	fs:SetTextColor(st.text[1], st.text[2], st.text[3])
	b:SetText(text)
	b:SetScript("OnEnter", function() bg:SetColorTexture(st.hover[1], st.hover[2], st.hover[3], 1) end)
	b:SetScript("OnLeave", function() bg:SetColorTexture(st.bg[1], st.bg[2], st.bg[3], 1) end)
	b:SetScript("OnMouseDown", function() fs:SetPoint("CENTER", 1, -1) end)
	b:SetScript("OnMouseUp", function() fs:SetPoint("CENTER", 0, 0) end)
	b:SetScript("OnClick", onClick)
	return b
end

M.Button = function(...) return button(...) end
M.Edges = function(...) return edges(...) end

local function editBox(parent, width)
	local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	eb:SetSize(width, ROW_H)
	eb:SetAutoFocus(false)
	ns.ApplyChatFont(eb, 12)
	eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	return eb
end

-- Üstten aşağı dizici: her öğe bir öncekinin altına, aradaki boşlukla.
local function stack(view, items)
	local y = -30 - 6
	for _, it in ipairs(items) do
		local obj, h, x = it[1], it[2], it[3] or 0
		if obj:IsShown() then
			y = y - (it.gap or GAP)
			obj:ClearAllPoints()
			obj:SetPoint("TOPLEFT", view, "TOPLEFT", PAD + x, y)
			if type(h) == "function" then h = h() end
			y = y - h
		end
	end
	return -y + PAD
end

local function textHeight(fs)
	return function() return math.max(fs:GetStringHeight() or 12, 12) end
end

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------

local function createPanel()
	local p = CreateFrame("Frame", "GuildCircleMain", UIParent)
	p:Hide()
	p:SetWidth(WIDTH)
	p:SetFrameStrata("DIALOG")
	p:SetClampedToScreen(true)
	p:SetMovable(true)
	p:EnableMouse(true)
	p:RegisterForDrag("LeftButton")
	local pos = ns.db.main
	if pos and pos.left then
		p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.left, pos.top)
	else
		p:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
	end
	p:SetScript("OnDragStart", p.StartMoving)
	p:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.db.main = { left = self:GetLeft(), top = self:GetTop() }
	end)
	tinsert(UISpecialFrames, "GuildCircleMain")

	local bg = p:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(p)
	bg:SetColorTexture(unpack(THEME.bg))
	edges(p, unpack(THEME.edge))
	-- Başlık şeridi: biraz açık zemin, altında ince altın çizgi, solda altın işaret.
	local head = p:CreateTexture(nil, "BACKGROUND", nil, 1)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(30)
	head:SetColorTexture(unpack(THEME.header))
	local rule = p:CreateTexture(nil, "BORDER")
	rule:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
	rule:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT")
	rule:SetHeight(1)
	rule:SetColorTexture(THEME.accent[1], THEME.accent[2], THEME.accent[3], 0.55)
	local mark = p:CreateTexture(nil, "ARTWORK")
	mark:SetSize(3, 14)
	mark:SetPoint("LEFT", head, "LEFT", PAD - 2, 0)
	mark:SetColorTexture(unpack(THEME.accent))

	p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ns.ApplyChatFont(p.title, 15)
	p.title:SetTextColor(1, 0.93, 0.80)
	p.title:SetPoint("LEFT", head, "LEFT", PAD + 6, 0)

	local close = CreateFrame("Button", nil, p)
	close:SetSize(30, 30)
	close:SetPoint("TOPRIGHT", 0, 0)
	local x = close:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	ns.ApplyChatFont(x, 16)
	x:SetPoint("CENTER", 0, 1)
	x:SetText("x")
	x:SetTextColor(unpack(THEME.muted))
	close:SetScript("OnEnter", function() x:SetTextColor(1, 0.93, 0.80) end)
	close:SetScript("OnLeave", function() x:SetTextColor(unpack(THEME.muted)) end)
	close:SetScript("OnClick", function() p:Hide() end)

	panel = p
end

local function newView()
	local v = CreateFrame("Frame", nil, panel)
	v:SetAllPoints(panel)
	v:Hide()
	return v
end

---------------------------------------------------------------------------
-- welcome
---------------------------------------------------------------------------

local function buildWelcome()
	local v = newView()
	v.title = L.ADDON
	v.intro = label(v, 13)
	v.intro:SetText(L.MAIN_INTRO)
	v.steps = {}
	for i, key in ipairs({ "STEP1", "STEP2", "STEP3" }) do
		local num = label(v, 13, 0.85, 0.63, 0.24)
		num:SetWidth(14)
		num:SetText(i)
		local fs = label(v, 12)
		fs:SetWidth(INNER - 18)
		fs:SetText(L[key])
		v.steps[i] = { num, fs }
	end
	v.note = label(v, 11, 0.60, 0.57, 0.52)
	v.note:SetText(L.INTRO_NOTE)
	v.err = label(v, 12, 1, 0.3, 0.3)
	v.create = button(v, L.BTN_CREATE, nil, function()
		if not (IsInGuild() and GetGuildInfo("player")) then
			v.err:SetText(L.LINK_NO_GUILD)
			v.err:Show()
			M.Layout()
			return
		end
		M.Show("create")
	end, "primary")
	v.join = button(v, L.BTN_HAVE_KEY, nil, function() M.Show("join") end)
	-- Bağlıyken tanıtım "Nasıl çalışır?" ile açılır; o zaman geri dönüş düğmesi görünür.
	v.back = button(v, L.BACK, nil, function() M.Show("linked") end)

	function v.Prepare()
		v.err:Hide()
		v.back:SetShown(ns.link ~= nil)
	end

	function v.Layout()
		local items = { { v.intro, textHeight(v.intro) } }
		for _, s in ipairs(v.steps) do
			items[#items + 1] = { s[2], textHeight(s[2]), 18, gap = 6 }
		end
		items[#items + 1] = { v.note, textHeight(v.note), gap = 10 }
		items[#items + 1] = { v.err, textHeight(v.err) }
		items[#items + 1] = { v.create, BTN_H, gap = 14 }
		items[#items + 1] = { v.join, BTN_H, gap = 6 }
		items[#items + 1] = { v.back, BTN_H, gap = 6 }
		local h = stack(v, items)
		for _, s in ipairs(v.steps) do
			s[1]:ClearAllPoints()
			s[1]:SetPoint("TOPLEFT", s[2], "TOPLEFT", -18, 0)
		end
		return h
	end
	return v
end

---------------------------------------------------------------------------
-- create
---------------------------------------------------------------------------

-- Renk kutusu: tıklayınca Blizzard renk seçicisi açılır. holder.color = { r, g, b }
local SWATCH = 20
local function colorSwatch(parent, holder)
	local s = CreateFrame("Button", nil, parent)
	s:SetSize(SWATCH, SWATCH)
	edges(s, unpack(THEME.edge))
	local tex = s:CreateTexture(nil, "ARTWORK")
	tex:SetPoint("TOPLEFT", 2, -2)
	tex:SetPoint("BOTTOMRIGHT", -2, 2)
	function s.Update()
		local c = holder.color
		tex:SetColorTexture(c.r, c.g, c.b, 1)
	end
	s:SetScript("OnEnter", function() edges(s, unpack(THEME.accent)) end)
	s:SetScript("OnLeave", function() edges(s, unpack(THEME.edge)) end)
	s:SetScript("OnClick", function()
		local c = holder.color
		local function apply(r, g, b)
			holder.color = { r = r, g = g, b = b }
			s.Update()
		end
		ColorPickerFrame:SetupColorPickerAndShow({
			r = c.r, g = c.g, b = c.b,
			hasOpacity = false,
			swatchFunc = function() apply(ColorPickerFrame:GetColorRGB()) end,
			cancelFunc = function(prev)
				if type(prev) == "table" then apply(prev.r, prev.g, prev.b) end
			end,
		})
		-- Bizim pencere DIALOG katında; seçici üstte kalsın.
		ColorPickerFrame:SetFrameStrata("FULLSCREEN_DIALOG")
	end)
	return s
end

local function buildCreate()
	local v = newView()
	local NAME_W = INNER - 70 - SWATCH - 8
	v.title = L.CREATE_TITLE
	v.ownHead = label(v, 11, 0.60, 0.57, 0.52)
	v.ownHead:SetText(L.CREATE_OWN)
	v.ownName = label(v, 13)
	v.ownName:SetWidth(NAME_W)
	v.ownTag = editBox(v, 56)
	v.ownTag:SetMaxLetters(8)
	v.own = {}
	v.ownSwatch = colorSwatch(v, v.own)
	v.othersHead = label(v, 11, 0.60, 0.57, 0.52)
	v.othersHead:SetText(L.CREATE_OTHERS)
	v.rows = {}
	v.shownRows = 1

	local function newRow()
		local row = {}
		row.name = editBox(v, NAME_W)
		row.name:SetMaxLetters(48)
		row.tag = editBox(v, 56)
		row.tag:SetMaxLetters(8)
		row.swatch = colorSwatch(v, row)
		row.hint = row.name:CreateFontString(nil, "OVERLAY", "GameFontDisable")
		ns.ApplyChatFont(row.hint, 12)
		row.hint:SetPoint("LEFT", 2, 0)
		row.hint:SetText(L.CREATE_NAME_HINT)
		row.tagAuto = true
		row.name:SetScript("OnTextChanged", function(self)
			local text = self:GetText() or ""
			row.hint:SetShown(text == "")
			if row.tagAuto then
				local taken = { [v.ownTag:GetText() or ""] = true }
				for _, r in ipairs(v.rows) do
					if r ~= row and r.name:IsShown() then taken[r.tag:GetText() or ""] = true end
				end
				row.settingTag = true
				row.tag:SetText(text ~= "" and ns.Link.UniqueTag(text, taken) or "")
				row.settingTag = false
			end
		end)
		row.tag:SetScript("OnTextChanged", function(_, userInput)
			if userInput and not row.settingTag then row.tagAuto = (row.tag:GetText() or "") == "" end
		end)
		row.name:SetScript("OnTabPressed", function() row.tag:SetFocus() end)
		v.rows[#v.rows + 1] = row
		return row
	end

	v.add = CreateFrame("Button", nil, v)
	v.add:SetSize(INNER, 18)
	v.addText = v.add:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ns.ApplyChatFont(v.addText, 12)
	v.addText:SetPoint("LEFT")
	v.addText:SetTextColor(0.85, 0.63, 0.24)
	v.addText:SetText(L.CREATE_ADD)
	v.add:SetScript("OnClick", function()
		if v.shownRows < MAX_OTHER_GUILDS then
			v.shownRows = v.shownRows + 1
			M.Layout()
			v.rows[v.shownRows].name:SetFocus()
		end
	end)
	v.tagInfo = label(v, 11, 0.60, 0.57, 0.52)
	v.tagInfo:SetText(L.CREATE_TAG_INFO)
	v.err = label(v, 12, 1, 0.3, 0.3)
	v.go = button(v, L.CREATE_BUTTON, nil, function() v.Submit() end, "primary")
	v.back = button(v, L.BACK, nil, function() M.Show(ns.link and "linked" or "welcome") end)

	function v.Prepare()
		local guild = IsInGuild() and GetGuildInfo("player") or "?"
		v.ownName:SetText(guild)
		v.ownTag:SetText(ns.Link.SuggestTag(guild))
		v.shownRows = 1
		v.own.color = ns.Link.DefaultColor(1)
		v.ownSwatch.Update()
		for i, r in ipairs(v.rows) do
			r.name:SetText("")
			r.tag:SetText("")
			r.tagAuto = true
			r.color = ns.Link.DefaultColor(i + 1)
			r.swatch.Update()
		end
		v.err:Hide()
	end

	function v.Submit()
		local guilds = { { name = v.ownName:GetText(), tag = strtrim(v.ownTag:GetText() or ""), color = v.own.color } }
		for i = 1, v.shownRows do
			local r = v.rows[i]
			local name = strtrim(r.name:GetText() or "")
			if name ~= "" then
				guilds[#guilds + 1] = { name = name, tag = strtrim(r.tag:GetText() or ""), color = r.color }
			end
		end
		local key, err = ns.Link.CreateFromGuilds(guilds)
		if key then
			local ok
			ok, err = ns.SetLinkString(key)
			if ok then
				M.Show("linked")
				return
			end
		end
		v.err:SetText(err)
		v.err:Show()
		M.Layout()
	end

	function v.Layout()
		while #v.rows < v.shownRows do
			local r = newRow()
			r.color = ns.Link.DefaultColor(#v.rows + 1)
			r.swatch.Update()
		end
		local items = {
			{ v.ownHead, textHeight(v.ownHead) },
			{ v.ownName, ROW_H, 2, gap = 4 },
			{ v.othersHead, textHeight(v.othersHead), gap = 12 },
		}
		for i, r in ipairs(v.rows) do
			local show = i <= v.shownRows
			r.name:SetShown(show)
			r.tag:SetShown(show)
			r.swatch:SetShown(show)
			if show then items[#items + 1] = { r.name, ROW_H, 6, gap = 6 } end
		end
		v.add:SetShown(v.shownRows < MAX_OTHER_GUILDS)
		items[#items + 1] = { v.add, 18, gap = 6 }
		items[#items + 1] = { v.tagInfo, textHeight(v.tagInfo) }
		items[#items + 1] = { v.err, textHeight(v.err) }
		items[#items + 1] = { v.go, BTN_H, gap = 14 }
		items[#items + 1] = { v.back, BTN_H, gap = 6 }
		local h = stack(v, items)
		v.ownName:SetHeight(ROW_H)
		v.ownName:SetJustifyV("MIDDLE")
		v.ownTag:ClearAllPoints()
		local ownY = select(5, v.ownName:GetPoint(1))
		v.ownSwatch:ClearAllPoints()
		v.ownSwatch:SetPoint("TOPRIGHT", v, "TOPRIGHT", -PAD, ownY - 1)
		v.ownTag:SetPoint("RIGHT", v.ownSwatch, "LEFT", -8, 0)
		for i = 1, v.shownRows do
			local r = v.rows[i]
			r.tag:ClearAllPoints()
			r.tag:SetPoint("LEFT", r.name, "RIGHT", 8, 0)
			r.swatch:ClearAllPoints()
			r.swatch:SetPoint("LEFT", r.tag, "RIGHT", 8, 0)
		end
		return h
	end
	return v
end

---------------------------------------------------------------------------
-- join
---------------------------------------------------------------------------

local function buildJoin()
	local v = newView()
	v.title = L.JOIN_TITLE
	v.help = label(v, 12)
	v.help:SetText(L.JOIN_HELP)
	v.key = editBox(v, INNER - 6)
	v.key:SetMaxLetters(4000)
	v.key:SetScript("OnEnterPressed", function() v.Submit() end)
	v.err = label(v, 12, 1, 0.3, 0.3)
	v.go = button(v, L.JOIN_BUTTON, nil, function() v.Submit() end, "primary")
	v.back = button(v, L.BACK, nil, function() M.Show(ns.link and "linked" or "welcome") end)

	function v.Prepare()
		v.key:SetText("")
		v.err:Hide()
	end

	function v.Focus() v.key:SetFocus() end

	function v.Submit()
		local ok, err = ns.SetLinkString(v.key:GetText())
		if ok then
			M.Show("linked")
		else
			v.err:SetText(err)
			v.err:Show()
			M.Layout()
		end
	end

	function v.Layout()
		return stack(v, {
			{ v.help, textHeight(v.help) },
			{ v.key, ROW_H, 6 },
			{ v.err, textHeight(v.err) },
			{ v.go, BTN_H, gap = 14 },
			{ v.back, BTN_H, gap = 6 },
		})
	end
	return v
end

---------------------------------------------------------------------------
-- linked
---------------------------------------------------------------------------

local function buildLinked()
	local v = newView()
	v.title = L.ADDON
	v.status = label(v, 13)
	v.guilds = label(v, 12, 0.85, 0.85, 0.85)
	v.warn = label(v, 12, 1, 0.6, 0.2)
	v.warn:SetText(L.NOT_MEMBER_WARN)
	v.keyHead = label(v, 11, 0.60, 0.57, 0.52)
	v.keyHead:SetText(L.LINKED_KEY)
	v.key = editBox(v, INNER - 6)
	v.key:SetMaxLetters(4000)
	-- Salt okunur: yazılırsa anahtara geri döner.
	v.key:SetScript("OnTextChanged", function(self, userInput)
		if userInput and ns.db.linkString then
			self:SetText(ns.db.linkString)
			self:HighlightText()
		end
	end)
	v.key:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	v.copy = button(v, L.COPY, nil, function()
		v.key:SetFocus()
		v.key:HighlightText()
		v.copyHint:Show()
		M.Layout()
	end)
	v.copyHint = label(v, 12, 0.35, 0.82, 0.48)
	v.copyHint:SetText(L.COPY_HINT)
	v.share = label(v, 11, 0.60, 0.57, 0.52)
	v.share:SetText(L.KEY_SHARE_HINT)
	v.chat = button(v, L.OPEN_CHAT, nil, function() M.OpenChat() end, "primary")
	v.roster = button(v, L.MEMBERS, nil, function() ns.RosterWindow.Toggle() end)
	local half = (INNER - 6) / 2
	v.settings = button(v, L.SETTINGS, half, function() ns.Options.Open() end)
	v.leave = button(v, L.LEAVE_BTN, half, function() M.Show("leave") end, "danger")
	v.help = CreateFrame("Button", nil, v)
	v.help:SetSize(INNER, 16)
	v.helpText = v.help:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ns.ApplyChatFont(v.helpText, 11)
	v.helpText:SetPoint("LEFT")
	v.helpText:SetTextColor(0.85, 0.63, 0.24)
	v.helpText:SetText(L.HOW_IT_WORKS)
	v.help:SetScript("OnClick", function() M.Show("welcome") end)

	function v.Prepare()
		v.copyHint:Hide()
		v.Refresh()
	end

	function v.Refresh()
		local link = ns.link
		if not link then return end
		local ready = ns.transport and ns.transport:IsReady()
		if ns.testMode then
			v.status:SetText("|cffffd24a" .. L.STATUS_TESTMODE .. "|r")
		elseif ready then
			v.status:SetText("|cff59d07a" .. L.STATUS_CONNECTED .. "|r")
		else
			v.status:SetText("|cffffd24a" .. L.STATUS_CONNECTING .. "|r")
		end
		v.guilds:SetText(ns.Link.DescribeColored(link))
		v.warn:SetShown(ns.myTag == nil)
		v.key:SetText(ns.db.linkString or "")
		v.key:SetCursorPosition(0)
	end

	function v.Layout()
		local h = stack(v, {
			{ v.status, textHeight(v.status) },
			{ v.guilds, textHeight(v.guilds), gap = 4 },
			{ v.warn, textHeight(v.warn) },
			{ v.keyHead, textHeight(v.keyHead), gap = 12 },
			{ v.key, ROW_H, 6, gap = 4 },
			{ v.copy, BTN_H, gap = 6 },
			{ v.copyHint, textHeight(v.copyHint), gap = 4 },
			{ v.share, textHeight(v.share) },
			{ v.chat, BTN_H, gap = 14 },
			{ v.roster, BTN_H, gap = 6 },
			{ v.settings, BTN_H, gap = 6 },
			{ v.help, 16, gap = 10 },
		})
		v.leave:ClearAllPoints()
		v.leave:SetPoint("LEFT", v.settings, "RIGHT", 6, 0)
		return h
	end
	return v
end

---------------------------------------------------------------------------
-- leave
---------------------------------------------------------------------------

local function buildLeave()
	local v = newView()
	v.title = L.LEAVE_TITLE
	v.text = label(v, 12)
	v.text:SetText(L.CONFIRM_LEAVE)
	v.yes = button(v, L.LEAVE_YES, nil, function()
		ns.LeaveLink()
		M.Show("welcome")
	end, "danger")
	v.no = button(v, L.CANCEL, nil, function() M.Show("linked") end)
	function v.Layout()
		return stack(v, {
			{ v.text, textHeight(v.text) },
			{ v.yes, BTN_H, gap = 14 },
			{ v.no, BTN_H, gap = 6 },
		})
	end
	return v
end

local BUILDERS = { welcome = buildWelcome, create = buildCreate, join = buildJoin, linked = buildLinked, leave = buildLeave }

---------------------------------------------------------------------------
-- Dışarıya açık
---------------------------------------------------------------------------

function M.Layout()
	if not current then return end
	panel:SetHeight(current.Layout())
end

-- name verilmezse duruma göre: bağlıysa "linked", değilse "welcome".
function M.Show(name)
	if not ns.db then return end
	if not name or (name == "linked" and not ns.link) then
		name = ns.link and "linked" or "welcome"
	end
	if not panel then createPanel() end
	local v = views[name]
	if not v then
		v = BUILDERS[name]()
		views[name] = v
	end
	if current and current ~= v then current:Hide() end
	current = v
	current.name = name
	panel.title:SetText(v.title)
	if v.Prepare then v.Prepare() end
	v:Show()
	panel:Show()
	M.Layout()
	if v.Focus then v.Focus() end
end

function M.Hide()
	if panel then panel:Hide() end
end

function M.IsShown()
	return panel ~= nil and panel:IsShown()
end

function M.Toggle()
	if M.IsShown() then M.Hide() else M.Show() end
end

function M.Current()
	return M.IsShown() and current and current.name or nil
end

-- Sohbet: ayrı pencere modunda pencereyi açar, sekme modunda sekmeyi öne getirir.
function M.OpenChat()
	ns.Display.SwitchTo(ns.db.mode)
end

local function refreshLinked()
	if current and current.name == "linked" and panel:IsShown() then
		current.Refresh()
		M.Layout()
	end
end
ns.Listen("TRANSPORT_READY", refreshLinked)
ns.Listen("MYTAG_CHANGED", refreshLinked)

-- İlk kurulum: bağlantısı olmayan oyuncuya tanıtım bir kez gösterilir.
ns.Listen("LINK_CHANGED", function(link)
	if ns.db.onboarded then return end
	ns.db.onboarded = true
	if not link then
		M.Show("welcome")
		ns.Print(L.WELCOME_CHAT)
	end
end)
