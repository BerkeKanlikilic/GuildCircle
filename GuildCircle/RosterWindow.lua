-- RosterWindow: bağlı guildlerin üyeleri (varsayılan: yalnız çevrimiçi olanlar). İlk açılışta oluşturulur; kapalıyken hiçbir şey sorulmaz.
-- Görünen kadar satır çizilir (kaydırınca aynı satırlar yeniden doldurulur).
local _, ns = ...
local L = ns.L

local ipairs, format = ipairs, string.format
local strfind, strlower = string.find, string.lower
local min, max, floor = math.min, math.max, math.floor

local W = {}
ns.RosterWindow = W

local WIDTH, PAD = 600, 12
local ROWS, ROW_H = 18, 18
local HEAD_H = 31
local TABS_PER_ROW, TAB_H, TAB_GAP = 5, 22, 4
local COLUMNS = {
	{ key = "tag", label = "COL_GUILD", x = 0, w = 70 },
	{ key = "full", label = "COL_NAME", x = 74, w = 180 },
	{ key = "level", label = "COL_LEVEL", x = 258, w = 50 },
	{ key = "rankIndex", label = "COL_RANK", x = 312, w = 110 },
	{ key = "zone", label = "COL_ZONE", x = 426, w = 136 },
}

-- Addonu kullananların satırındaki küçük simge, isim sütununun sağ ucunda.
local ICON = "Interface\\AddOns\\GuildCircle\\Media\\icon"
local MARK = 11

local frame
local selected = "all"          -- "all" ya da guild etiketi
local sortKey, sortDesc = "full", false
local showOffline = false       -- kaydedilmez: her girişte yalnız çevrimiçiler
local offset = 0
local shown = {}

---------------------------------------------------------------------------
-- Liste
---------------------------------------------------------------------------

local function compare(a, b)
	-- Çevrimiçi olanlar hep üstte.
	if (a.offline or false) ~= (b.offline or false) then return not a.offline end
	local x, y = a[sortKey], b[sortKey]
	if x ~= y then
		if sortDesc then return x > y end
		return x < y
	end
	if a.full ~= b.full then return a.full < b.full end
	return a.tag < b.tag
end

local function add(list, query)
	for _, m in ipairs(list) do
		if query == "" or strfind(strlower(m.full), query, 1, true) then shown[#shown + 1] = m end
	end
end

local function collect()
	wipe(shown)
	local query = strlower(frame.search:GetText() or "")
	for _, g in ipairs(ns.link.guilds) do
		local d = (selected == "all" or selected == g.tag) and ns.Members.Get(g.tag)
		if d then
			add(d.list, query)
			if showOffline then add((ns.Members.Offline(g.tag)), query) end
		end
	end
	table.sort(shown, compare)
end

local TRACK = ROWS * ROW_H
local function thumbHeight()
	return max(24, floor(TRACK * ROWS / max(#shown, 1)))
end

local function drawRows()
	offset = max(0, min(offset, #shown - ROWS))
	for i, row in ipairs(frame.rows) do
		local m = shown[offset + i]
		row.member = m
		if m then
			local cells = row.cells
			local r, g, b = ns.Display.Color({ tag = m.tag })
			cells[1]:SetText(m.tag)
			cells[1]:SetTextColor(r, g, b)
			local hex = ns.Display.ClassColor(m.class)
			if m.offline then hex = "ff808080" end
			cells[2]:SetText(hex and format("|c%s%s|r", hex, m.full) or m.full)
			cells[3]:SetText(m.level > 0 and m.level or "")
			cells[4]:SetText(m.rank)
			cells[5]:SetText(m.offline and L.OFFLINE or m.zone)
			row.mark:SetShown(ns.Members.HasAddon(m.tag, m.key))
			row.mark:SetDesaturated(m.offline or false)
			row.mark:SetAlpha(m.offline and 0.35 or 0.65)
			local c = m.offline and 0.5 or 0.85
			for n = 3, 5 do cells[n]:SetTextColor(c, c, c) end
			row:Show()
		else
			row:Hide()
		end
	end
	local over = #shown - ROWS
	frame.bar:SetShown(over > 0)
	if over > 0 then
		local h = thumbHeight()
		frame.thumb:SetHeight(h)
		frame.thumb:ClearAllPoints()
		frame.thumb:SetPoint("TOP", frame.bar, "TOP", 0, -floor((TRACK - h) * offset / over))
	end
	frame.empty:SetShown(#shown == 0)
end

local function drawTabs()
	local tabs = frame.tabs
	local function set(i, id, text)
		local t = tabs[i]
		if not t then
			t = ns.Main.Button(frame, "", 112, function(self)
				selected, offset = self.id, 0
				W.Refresh()
			end)
			t:SetHeight(TAB_H)
			t:SetPoint("TOPLEFT", PAD + ((i - 1) % TABS_PER_ROW) * (112 + TAB_GAP),
				-(HEAD_H + 8 + floor((i - 1) / TABS_PER_ROW) * (TAB_H + TAB_GAP)))
			tabs[i] = t
		end
		t.id = id
		t:SetText(text)
		if id == selected then
			ns.Main.Edges(t, 0.90, 0.70, 0.32, 1)
		else
			ns.Main.Edges(t, 0.30, 0.27, 0.22, 1)
		end
		t:Show()
	end
	local guilds = ns.link.guilds
	set(1, "all", L.MEMBERS_ALL)
	for i, g in ipairs(guilds) do
		local d = ns.Members.Get(g.tag)
		set(i + 1, g.tag, not d and (g.tag .. " ?")
			or d.gone and format("%s ?/%d", g.tag, d.total) or format("%s %d/%d", g.tag, #d.list, d.total))
	end
	for i = #guilds + 2, #tabs do tabs[i]:Hide() end
	-- Guild sayısına göre sekmeler birden çok satır olabilir; altındaki her şey ona göre iner.
	local lines = floor(#guilds / TABS_PER_ROW) + 1
	local top = HEAD_H + 8 + lines * (TAB_H + TAB_GAP) + 4
	frame.search:ClearAllPoints()
	frame.search:SetPoint("TOPLEFT", PAD + 6, -top)
	frame.head:ClearAllPoints()
	frame.head:SetPoint("TOPLEFT", PAD, -(top + 28))
	frame:SetHeight(top + 28 + 20 + ROWS * ROW_H + 50)
end

local function age(at)
	local m = floor(max(0, time() - at) / 60)
	if m < 1 then return L.AGE_NOW end
	if m < 60 then return format(L.AGE_MIN, m) end
	if m < 1440 then return format(L.AGE_HOUR, floor(m / 60)) end
	return format(L.AGE_DAY, floor(m / 1440))
end

local function drawStatus()
	local waiting, none, loading, old, oldNone, hidden
	for _, g in ipairs(ns.link.guilds) do
		if selected == "all" or selected == g.tag then
			local d, why = ns.Members.Get(g.tag)
			if not d then
				if why == "none" then none = none and (none .. ", " .. g.tag) or g.tag
				else waiting = waiting and (waiting .. ", " .. g.tag) or g.tag end
			elseif d.old then
				local s = format("%s (%s)", g.tag, age(d.at))
				if why == "none" then oldNone = oldNone and (oldNone .. ", " .. s) or s
				else old = old and (old .. ", " .. s) or s end
				if d.gone and not showOffline then hidden = true end
			elseif showOffline then
				local _, done = ns.Members.Offline(g.tag)
				if not done then loading = loading and (loading .. ", " .. g.tag) or g.tag end
			end
		end
	end
	if none then
		frame.status:SetText("|cffffd24a" .. format(L.MEMBERS_NO_ANSWER, none) .. "|r")
	elseif waiting then
		frame.status:SetText("|cffffd24a" .. format(L.MEMBERS_WAITING, waiting) .. "|r")
	elseif oldNone or old then
		local s = oldNone and format(L.MEMBERS_OLD_NONE, oldNone) or format(L.MEMBERS_OLD, old)
		if hidden then s = s .. " " .. L.MEMBERS_OLD_TICK end
		frame.status:SetText("|cffffd24a" .. s .. "|r")
	elseif loading then
		frame.status:SetText("|cffffd24a" .. format(L.MEMBERS_LOADING, loading) .. "|r")
	else
		frame.status:SetText("")
	end
end

function W.Refresh()
	if not W.IsShown() then return end
	if not ns.link then return W.Hide() end
	if selected ~= "all" and not ns.link.byTag[selected] then selected = "all" end
	drawTabs()
	collect()
	drawRows()
	drawStatus()
	for _, h in ipairs(frame.headers) do
		h.arrow:SetShown(h.key == sortKey)
		if sortDesc then h.arrow:SetTexCoord(0, 0.5625, 1, 0) else h.arrow:SetTexCoord(0, 0.5625, 0, 1) end
	end
end

---------------------------------------------------------------------------
-- Kaydırma çubuğu: tutamaç sürüklenir, boş yere basınca tutamaç oraya gelir ve sürükleme oradan sürer.
-- OnUpdate yalnız fare basılıyken bağlıdır.
---------------------------------------------------------------------------

-- İmlecin çubuğun tepesinden uzaklığı
local function cursorDepth(bar)
	local _, y = GetCursorPosition()
	return bar:GetTop() - y / bar:GetEffectiveScale()
end

local function stopDrag(bar)
	bar:SetScript("OnUpdate", nil)
	bar.grab = nil
	frame.thumb:SetAlpha(0.6)
end

local function dragTo(bar)
	if not IsMouseButtonDown("LeftButton") then return stopDrag(bar) end
	local over = #shown - ROWS
	local room = TRACK - thumbHeight()
	if over <= 0 or room <= 0 then return end
	local new = floor((cursorDepth(bar) - bar.grab) / room * over + 0.5)
	new = max(0, min(new, over))
	if new ~= offset then
		offset = new
		drawRows()
	end
end

local function startDrag(bar, mouse)
	if mouse ~= "LeftButton" then return end
	local over = #shown - ROWS
	if over <= 0 then return end
	local h = thumbHeight()
	local top = (TRACK - h) * offset / over
	local depth = cursorDepth(bar)
	-- Tutamacın neresinden tutulduysa orası imlecin altında kalır; dışına basıldıysa ortası.
	bar.grab = (depth >= top and depth <= top + h) and depth - top or h / 2
	frame.thumb:SetAlpha(1)
	bar:SetScript("OnUpdate", dragTo)
	dragTo(bar)
end

---------------------------------------------------------------------------
-- Pencere
---------------------------------------------------------------------------

local function text(parent, size, r, g, b)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	ns.ApplyChatFont(fs, size)
	fs:SetJustifyH("LEFT")
	if r then fs:SetTextColor(r, g, b) end
	return fs
end

local function whisper(row, mouse)
	local m = row.member
	if not m or m.key == ns.myKey or (m.offline and mouse == "LeftButton") then return end
	-- Sohbetteki isim linkiyle aynı yol: sol tık fısıltı, sağ tık Blizzard'ın oyuncu menüsü.
	SetItemRef("player:" .. m.full, format("[%s]", m.full), mouse, ns.Tab.GetFrame() or DEFAULT_CHAT_FRAME)
end

local function create()
	local T = ns.Main.THEME
	local f = CreateFrame("Frame", "GuildCircleRoster", UIParent)
	f:Hide()
	f:SetWidth(WIDTH)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	local pos = ns.db.rosterPos
	if pos and pos.left then
		f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.left, pos.top)
	else
		f:SetPoint("CENTER")
	end
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.db.rosterPos = { left = self:GetLeft(), top = self:GetTop() }
	end)
	tinsert(UISpecialFrames, "GuildCircleRoster")

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(f)
	bg:SetColorTexture(unpack(T.bg))
	ns.Main.Edges(f, unpack(T.edge))
	local head = f:CreateTexture(nil, "BACKGROUND", nil, 1)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(HEAD_H - 1)
	head:SetColorTexture(unpack(T.header))
	local title = text(f, 15, 1, 0.93, 0.80)
	title:SetPoint("LEFT", head, "LEFT", PAD, 0)
	title:SetText(L.MEMBERS)

	local close = CreateFrame("Button", nil, f)
	close:SetSize(30, 30)
	close:SetPoint("TOPRIGHT", 0, 0)
	local x = text(close, 16, unpack(T.muted))
	x:SetPoint("CENTER", 0, 1)
	x:SetText("x")
	close:SetScript("OnEnter", function() x:SetTextColor(1, 0.93, 0.80) end)
	close:SetScript("OnLeave", function() x:SetTextColor(unpack(T.muted)) end)
	close:SetScript("OnClick", function() W.Hide() end)

	f.tabs = {}

	local search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	search:SetSize(200, 20)
	search:SetAutoFocus(false)
	ns.ApplyChatFont(search, 12)
	local hint = text(search, 12, unpack(T.muted))
	hint:SetPoint("LEFT", 2, 0)
	hint:SetText(L.MEMBERS_SEARCH)
	search:SetScript("OnTextChanged", function(self)
		hint:SetShown((self:GetText() or "") == "")
		offset = 0
		W.Refresh()
	end)
	search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	f.search = search

	local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
	cb:SetSize(24, 24)
	cb:SetPoint("LEFT", search, "RIGHT", 14, 0)
	local cbText = text(cb, 12, 0.85, 0.85, 0.85)
	cbText:SetPoint("LEFT", cb, "RIGHT", 3, 0)
	cbText:SetText(L.MEMBERS_OFFLINE)
	cb:SetScript("OnClick", function(self)
		showOffline, offset = self:GetChecked() and true or false, 0
		ns.Members.WantOffline(showOffline)
		W.Refresh()
	end)
	f.offline = cb

	local headRow = CreateFrame("Frame", nil, f)
	headRow:SetSize(WIDTH - PAD * 2, 20)
	f.head = headRow
	f.headers = {}
	for i, c in ipairs(COLUMNS) do
		local h = CreateFrame("Button", nil, headRow)
		h:SetSize(c.w, 20)
		h:SetPoint("LEFT", c.x, 0)
		h.key = c.key
		local fs = text(h, 12, unpack(T.accent))
		fs:SetPoint("LEFT")
		fs:SetText(L[c.label])
		h.arrow = h:CreateTexture(nil, "ARTWORK")
		h.arrow:SetSize(9, 8)
		h.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
		h.arrow:SetPoint("LEFT", fs, "RIGHT", 4, 0)
		h:SetScript("OnClick", function()
			if sortKey == c.key then
				sortDesc = not sortDesc
			else
				sortKey, sortDesc = c.key, c.key == "level"
			end
			offset = 0
			W.Refresh()
		end)
		f.headers[i] = h
	end

	local list = CreateFrame("Frame", nil, f)
	list:SetSize(WIDTH - PAD * 2, ROWS * ROW_H)
	list:SetPoint("TOPLEFT", headRow, "BOTTOMLEFT")
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - delta * 3
		drawRows()
	end)
	f.list = list
	f.rows = {}
	for i = 1, ROWS do
		local row = CreateFrame("Button", nil, list)
		row:SetSize(WIDTH - PAD * 2 - 10, ROW_H)
		row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(row)
		hl:SetColorTexture(1, 1, 1, 0.07)
		row.cells = {}
		for n, c in ipairs(COLUMNS) do
			local fs = text(row, 12, 0.85, 0.85, 0.85)
			fs:SetPoint("LEFT", c.x, 0)
			fs:SetWidth(c.key == "full" and c.w - MARK - 4 or c.w)
			fs:SetWordWrap(false)
			row.cells[n] = fs
		end
		row.mark = row:CreateTexture(nil, "ARTWORK")
		row.mark:SetSize(MARK, MARK)
		row.mark:SetPoint("LEFT", COLUMNS[2].x + COLUMNS[2].w - MARK, 0)
		row.mark:SetTexture(ICON)
		row:SetScript("OnClick", whisper)
		f.rows[i] = row
	end
	-- Kolay tutulsun diye tıklanan alan, görünen çubuktan geniş.
	local bar = CreateFrame("Button", nil, list)
	bar:SetSize(16, TRACK)
	bar:SetPoint("TOPRIGHT", 6, 0)
	local rail = bar:CreateTexture(nil, "BACKGROUND")
	rail:SetPoint("TOP")
	rail:SetSize(6, TRACK)
	rail:SetColorTexture(1, 1, 1, 0.05)
	f.thumb = bar:CreateTexture(nil, "ARTWORK")
	f.thumb:SetWidth(6)
	f.thumb:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 1)
	f.thumb:SetAlpha(0.6)
	bar:SetScript("OnEnter", function() f.thumb:SetAlpha(1) end)
	bar:SetScript("OnLeave", function(self) if not self.grab then f.thumb:SetAlpha(0.6) end end)
	bar:SetScript("OnMouseDown", startDrag)
	bar:SetScript("OnMouseUp", stopDrag)
	bar:SetScript("OnHide", stopDrag)
	f.bar = bar
	f.empty = text(list, 12, unpack(T.muted))
	f.empty:SetPoint("TOPLEFT", 0, -6)
	f.empty:SetText(L.MEMBERS_EMPTY)

	f.status = text(f, 11, unpack(T.muted))
	f.status:SetPoint("BOTTOMLEFT", PAD, 10)
	f.status:SetWidth(WIDTH - PAD * 2)
	f.status:SetWordWrap(true)

	f:SetScript("OnHide", function() ns.Members.Watch(false) end)
	frame = f
end

function W.IsShown() return frame ~= nil and frame:IsShown() end

function W.Show()
	if not ns.link then return ns.Main.Show() end
	if not frame then create() end
	frame:Show()
	ns.Members.Watch(true)
	W.Refresh()
end

function W.Hide()
	if frame then frame:Hide() end
end

function W.Toggle()
	if W.IsShown() then W.Hide() else W.Show() end
end

---------------------------------------------------------------------------
-- Oyunun guild penceresinde (J) sağdaki simge sekmelerinin altına GuildCircle simgesi.
-- Blizzard'ın hiçbir fonksiyonuna kanca takılmaz (taint): yerimizi, guild penceresi açıkken çalışan kendi
-- çerçevemiz belirler. Sekmelerin bir kısmı guilde ve görünüme göre gizlenir; son görünenin altına geçeriz,
-- hiçbiri yoksa (küçültülmüş görünüm, guild arama) biz de gizleniriz.
---------------------------------------------------------------------------

local GUILD_TABS = { "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }
local PLACE_EVERY = 0.2
local guildTab

local function placeGuildTab()
	local last
	for _, k in ipairs(GUILD_TABS) do
		local t = CommunitiesFrame[k]
		if t and t:IsShown() then last = t end
	end
	guildTab.check:SetShown(W.IsShown())
	if last ~= guildTab.anchor then
		guildTab.anchor = last or false
		guildTab:ClearAllPoints()
		if last then guildTab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -20) end
	end
	guildTab:SetShown(last ~= nil)
end

local function createGuildTab()
	if guildTab or not CommunitiesFrame or not CommunitiesFrame.ChatTab then return end
	local holder = CreateFrame("Frame", nil, CommunitiesFrame)
	local b = CreateFrame("Button", "GuildCircleGuildTab", holder)
	b:SetSize(32, 32)
	b:SetFrameLevel(510)
	b.anchor = false
	-- Blizzard'ın RightSideTabTemplate görünümü
	local back = b:CreateTexture(nil, "BORDER")
	back:SetTexture("Interface\\SpellBook\\SpellBook-SkillLineTab")
	back:SetSize(64, 64)
	back:SetPoint("TOPLEFT", -3, 11)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON)
	icon:SetSize(30, 30)
	icon:SetPoint("CENTER")
	b.check = b:CreateTexture(nil, "OVERLAY")
	b.check:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	b.check:SetBlendMode("ADD")
	b.check:SetAllPoints(b)
	b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	b:SetScript("OnClick", function()
		W.Toggle()
		placeGuildTab()
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.ADDON)
		GameTooltip:AddLine(L.MEMBERS, 1, 1, 1)
		ns.MinimapButton.TooltipFont(true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function()
		GameTooltip:Hide()
		ns.MinimapButton.TooltipFont(false)
	end)
	guildTab = b
	local wait = 0
	holder:SetScript("OnShow", placeGuildTab)
	holder:SetScript("OnUpdate", function(_, elapsed)
		wait = wait + elapsed
		if wait < PLACE_EVERY then return end
		wait = 0
		placeGuildTab()
	end)
	placeGuildTab()
end

-- Guild penceresi ilk açılışta yüklenen ayrı bir Blizzard addonudur; başka bir addon önceden yüklemiş olabilir.
ns.On("ADDON_LOADED", function(name)
	if name == "Blizzard_Communities" then createGuildTab() end
end)
ns.On("PLAYER_LOGIN", createGuildTab)

ns.Listen("MEMBERS_CHANGED", W.Refresh)
-- Ortak sohbetten çıkılınca ya da başka birine geçilince pencere kapanır.
ns.Listen("HISTORY_CLEARED", W.Hide)
-- Pencere, girişte kanala bağlanmadan açıldıysa açık kalır ve bilgiler yeniden istenir.
local function restart()
	if not W.IsShown() then return end
	ns.Members.Watch(true)
	W.Refresh()
end
ns.Listen("LINK_CHANGED", restart)
ns.Listen("MYTAG_CHANGED", restart)
