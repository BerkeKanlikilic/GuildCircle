-- Options: Settings API (canvas) paneli. Bileşenler panel ilk açıldığında oluşturulur.
local ADDON, ns = ...
local L = ns.L

local O = {}
ns.Options = O

local panel = CreateFrame("Frame")
panel.name = L.OPT_TITLE
panel:Hide()
local category
local built = false
local w = {}
O._w = w -- test ortamı için

local FONT_SIZE = { GameFontNormalLarge = 16, GameFontNormal = 13, GameFontHighlight = 13, GameFontHighlightSmall = 12 }

local function label(parent, text, template)
	template = template or "GameFontHighlight"
	local fs = parent:CreateFontString(nil, "ARTWORK", template)
	ns.ApplyChatFont(fs, FONT_SIZE[template])
	fs:SetText(text)
	return fs
end

-- Blizzard menü satırlarına da sohbet fontu (Türkçe harfler için).
local function menuFont(button)
	local fs = button.fontString or (button.GetFontString and button:GetFontString())
	if fs then ns.ApplyChatFont(fs, 13) end
end

local function withFont(desc)
	if desc and desc.AddInitializer then desc:AddInitializer(menuFont) end
	return desc
end

local function checkbox(text, onClick)
	local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	cb:SetSize(26, 26)
	local fs = label(panel, text)
	fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
	cb:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
	return cb
end

local function button(text, width, onClick)
	local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	b:SetSize(width, 24)
	b:SetText(text)
	local fs = b:GetFontString()
	ns.ApplyChatFont(fs, 12)
	-- Yazı sığmazsa düğme genişler (sohbet fontu oyun fontundan geniş olabilir).
	local need = (fs:GetStringWidth() or 0) + 28
	if need > width then b:SetWidth(need) end
	b:SetScript("OnClick", onClick)
	return b
end

local function refresh()
	if not built then return end
	local db = ns.db
	w.modeTab:SetChecked(db.mode == "tab")
	w.modePop:SetChecked(db.mode == "popout")
	w.tabPick:SetText(string.format(L.OPT_TAB_PICK, ns.Tab.CurrentName()))
	w.tabPick:SetEnabled(db.mode == "tab")
	w.swatch.tex:SetColorTexture(db.color.r, db.color.g, db.color.b)
	w.fullNames:SetChecked(db.fullNames)
	w.linkText:SetText(ns.link and not ns.testMode and ns.Link.Describe(ns.link) or L.OPT_LINK_NONE)
	w.minimap:SetChecked(not db.minimap.hide)
	local chosen = (db.language == "en" or db.language == "tr") and db.language or ns.language
	w.langEN:SetChecked(chosen == "en")
	w.langTR:SetChecked(chosen == "tr")
	local pending = chosen ~= ns.language
	w.langReload:SetShown(pending)
	w.langNote:SetShown(pending)
	w.mini:SetChecked(db.mini.shown)
end

local function openTabMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		-- Menü yoksa sıradaki pencereye geç.
		local list = ns.Tab.List()
		if #list == 0 then return end
		local nextIdx = 1
		for i, item in ipairs(list) do
			if item.id == ns.db.tabID then nextIdx = i % #list + 1 end
		end
		ns.Tab.Select(list[nextIdx].id)
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		for _, item in ipairs(ns.Tab.List()) do
			withFont(root:CreateRadio(item.name, function(id) return ns.db.tabID == id end,
				function(id) ns.Tab.Select(id) end, item.id))
		end
		withFont(root:CreateButton(L.OPT_TAB_NEW, function()
			ns.Tab.CreateOwn()
			ns.Signal("SETTINGS_CHANGED")
		end))
	end)
end

local function openColorPicker()
	local c = ns.db.color
	local function apply(r, g, b)
		c.r, c.g, c.b = r, g, b
		ns.Signal("SETTINGS_CHANGED")
	end
	ColorPickerFrame:SetupColorPickerAndShow({
		r = c.r, g = c.g, b = c.b,
		hasOpacity = false,
		swatchFunc = function() apply(ColorPickerFrame:GetColorRGB()) end,
		cancelFunc = function(prev)
			if type(prev) == "table" then apply(prev.r, prev.g, prev.b) end
		end,
	})
end

local function build()
	built = true
	local title = label(panel, L.OPT_TITLE, "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)

	local h1 = label(panel, L.OPT_DISPLAY, "GameFontNormal")
	h1:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -20)

	w.modePop = checkbox(L.OPT_MODE_POPOUT, function() ns.Display.SwitchTo("popout") end)
	w.modePop:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 0, -6)
	w.modeTab = checkbox(L.OPT_MODE_TAB, function() ns.Display.SwitchTo("tab") end)
	w.modeTab:SetPoint("TOPLEFT", w.modePop, "BOTTOMLEFT", 0, -2)

	w.tabPick = button("", 240, function(self) openTabMenu(self) end)
	w.tabPick:SetPoint("LEFT", w.modeTab, "RIGHT", 140, 0)

	w.toggleWindow = button(L.OPT_SHOW_WINDOW, 180, function() ns.PopOut.Toggle() end)
	w.toggleWindow:SetPoint("LEFT", w.modePop, "RIGHT", 140, 0)

	local h2 = label(panel, L.OPT_COLOR, "GameFontNormal")
	h2:SetPoint("TOPLEFT", w.modeTab, "BOTTOMLEFT", 0, -18)
	local swatch = CreateFrame("Button", nil, panel, "BackdropTemplate")
	swatch:SetSize(22, 22)
	swatch:SetPoint("LEFT", h2, "RIGHT", 12, 0)
	swatch:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10 })
	swatch.tex = swatch:CreateTexture(nil, "ARTWORK")
	swatch.tex:SetPoint("TOPLEFT", 3, -3)
	swatch.tex:SetPoint("BOTTOMRIGHT", -3, 3)
	swatch:SetScript("OnClick", openColorPicker)
	w.swatch = swatch

	w.fullNames = checkbox(L.OPT_FULLNAME, function(v)
		ns.db.fullNames = v
		ns.Signal("SETTINGS_CHANGED")
	end)
	w.fullNames:SetPoint("TOPLEFT", h2, "BOTTOMLEFT", 0, -12)
	w.minimap = checkbox(L.OPT_MINIMAP, function(v) ns.MinimapButton.SetShown(v) end)
	w.minimap:SetPoint("TOPLEFT", w.fullNames, "BOTTOMLEFT", 0, -2)
	w.mini = checkbox(L.OPT_MINI, function(v) ns.Mini.SetShown(v) end)
	w.mini:SetPoint("TOPLEFT", w.minimap, "BOTTOMLEFT", 0, -2)

	local h3 = label(panel, L.OPT_LINK, "GameFontNormal")
	local h4 = label(panel, L.OPT_LANGUAGE, "GameFontNormal")
	h4:SetPoint("TOPLEFT", w.mini, "BOTTOMLEFT", 0, -18)
	w.langEN = checkbox("English", function() ns.SetLanguage("en"); refresh() end)
	w.langEN:SetPoint("TOPLEFT", h4, "BOTTOMLEFT", 0, -6)
	w.langTR = checkbox("Türkçe", function() ns.SetLanguage("tr"); refresh() end)
	w.langTR:SetPoint("LEFT", w.langEN, "RIGHT", 120, 0)
	-- Seçim şimdiki dilden farklıysa: iki dilli not ve yeniden yükleme düğmesi.
	w.langReload = button(L.LANG_RELOAD_YES, 170, function() ReloadUI() end)
	w.langReload:SetPoint("LEFT", w.langTR, "RIGHT", 90, 0)
	w.langNote = label(panel, L.LANG_RELOAD, "GameFontHighlightSmall")
	w.langNote:SetPoint("TOPLEFT", w.langEN, "BOTTOMLEFT", 4, -2)

	h3:SetPoint("TOPLEFT", w.langEN, "BOTTOMLEFT", 0, -24)
	w.linkText = label(panel, "", "GameFontHighlightSmall")
	w.linkText:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, -6)
	w.linkText:SetPoint("RIGHT", panel, "RIGHT", -16, 0)
	w.linkText:SetJustifyH("LEFT")

	w.openMain = button(L.OPT_OPEN_MAIN, 220, function() ns.Main.Show() end)
	w.openMain:SetPoint("TOPLEFT", w.linkText, "BOTTOMLEFT", 0, -10)

	-- Yapımcı satırı: ad ve sürüm TOC dosyasından gelir.
	local meta = C_AddOns and C_AddOns.GetAddOnMetadata
	local version, author = meta and meta(ADDON, "Version"), meta and meta(ADDON, "Author")
	if version and author then
		w.credit = label(panel, string.format(L.OPT_CREDIT, version, author), "GameFontHighlightSmall")
		w.credit:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -16, 12)
	end
end

panel:SetScript("OnShow", function()
	if not built then build() end
	refresh()
end)

ns.Listen("SETTINGS_CHANGED", refresh)
ns.Listen("LINK_CHANGED", refresh)

ns.Listen("DB_READY", function()
	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, L.OPT_TITLE)
		Settings.RegisterAddOnCategory(category)
	end
end)

function O.Open()
	if category and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	end
end
