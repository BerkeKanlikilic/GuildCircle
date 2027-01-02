-- Sekme modu: mesajlar seçilen sohbet penceresine AddMessage ile yazılır. Seçim yoksa bir kez kendi
-- "Birleşik" sekmemiz açılır (FCF_OpenNewWindow).
local _, ns = ...
local L = ns.L

local Tab = {}
ns.Tab = Tab

local function usable(id)
	if not id or not GetChatWindowInfo then return false end
	local name, _, _, _, _, _, shown, _, docked = GetChatWindowInfo(id)
	return name ~= nil and name ~= "" and (shown or docked) and _G["ChatFrame" .. id] ~= nil
end

-- Satır arası boşluk verdiğimiz pencereler; sekme kapanınca geri alınır (Blizzard pencereyi yeniden kullanır).
local spaced = setmetatable({}, { __mode = "k" })

local function addLine(frame, e)
	frame:AddMessage(ns.Display.Format(e), ns.Display.Color(e))
end

-- Sekme adı yalnız ASCII: sohbet sekmesi Blizzard fontuyla çizilir, Türkçe harfleri kutu gösterir.
-- Eski sürümün açtığı "Birleşik" sekmesi de bizim sayılır ve yeni adla değiştirilir.
local LEGACY_NAMES = { ["Birleşik"] = true, ["Ortak"] = true, ["GuildBridge"] = true }

local function isOwnName(name)
	return name == L.TAB_NAME or (name ~= nil and LEGACY_NAMES[name] == true)
end

-- Sekme bu oturumda görüldü mü. Görülmeden numarasına güvenilmez: ayar hesap genelinde, sohbet pencereleri
-- ise karaktere özeldir; aynı numara başka karakterde başka bir sekme olabilir. O yüzden ada da bakılır.
local seen = false

local function sameTab(id)
	if not usable(id) then return false end
	local want, name = ns.db.tabName, (GetChatWindowInfo(id))
	return want == nil or name == want or (isOwnName(want) and isOwnName(name))
end

function Tab.GetFrame()
	local id = ns.db.tabID
	if seen then return usable(id) and _G["ChatFrame" .. id] or nil end
	if not id then return nil end
	if sameTab(id) then return _G["ChatFrame" .. id] end
	if ns.db.tabName then
		for i = 1, (NUM_CHAT_WINDOWS or 10) do
			if sameTab(i) then
				ns.db.tabID = i
				return _G["ChatFrame" .. i]
			end
		end
	end
	return nil
end

local function remember(id)
	ns.db.tabID, ns.db.tabName = id, (GetChatWindowInfo(id))
	seen = true
end

function Tab.IsOwn(frame)
	local id = frame and frame ~= DEFAULT_CHAT_FRAME and frame.GetID and frame:GetID()
	return id and isOwnName((GetChatWindowInfo(id))) or false
end

-- Kendi sekmemizi açar (önceden açtıysak ve hâlâ duruyorsa onu kullanır).
function Tab.CreateOwn()
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		if usable(i) and isOwnName((GetChatWindowInfo(i))) then
			local f = _G["ChatFrame" .. i]
			if GetChatWindowInfo(i) ~= L.TAB_NAME and FCF_SetWindowName then FCF_SetWindowName(f, L.TAB_NAME) end
			remember(i)
			return f
		end
	end
	if not FCF_OpenNewWindow then return nil end
	local frame, idx = FCF_OpenNewWindow(L.TAB_NAME, true)
	if not frame then return nil end
	remember(idx or frame:GetID())
	ns.HistoryIterate(addLine, frame)
	return frame
end

function Tab.Select(id)
	remember(id)
	ns.Signal("SETTINGS_CHANGED")
end

---------------------------------------------------------------------------
-- Sekme parlaması. Normalde Blizzard'ınki kullanılır (sekme açılınca kendisi durdurur). Bazı sohbet
-- addonları (ör. EllesmereUI Chat) Blizzard sekmelerini saydam yapıp kendi sekmelerini çizer ve yalnız
-- fısıltıyı parlatır: o zaman sekmenin yerinde kendi parlamamızı çizeriz. Sohbet penceresine OnShow
-- kancası takılmaz (Blizzard'ın sekme koduna taint bulaştırır); seçim, parlarken OnUpdate ile izlenir.
---------------------------------------------------------------------------

local function isOpen(f)
	if f.isDocked and FCFDock_GetSelectedWindow and GENERAL_CHAT_DOCK then
		return FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK) == f
	end
	return f:IsShown()
end

local function blizzardTabsHidden()
	local dock = GeneralDockManager
	local alpha = dock and dock:GetAlpha()
	return alpha ~= nil and (ns.IsSecret(alpha) or alpha == 0)
end

local glow

local function stopGlow()
	if not glow then return end
	glow.target = false
	glow:SetScript("OnUpdate", nil)
	glow:Hide()
end

local function onGlowUpdate(self)
	local f = self.target
	if not f or ns.db.mode ~= "tab" or not ns.link or f ~= Tab.GetFrame() or isOpen(f) then return stopGlow() end
	self:SetAlpha(0.6 + 0.4 * math.sin(GetTime() * 5))
end

local function startGlow(f)
	local tab = _G["ChatFrame" .. f:GetID() .. "Tab"]
	if not tab then return end
	if not glow then
		glow = CreateFrame("Frame", nil, UIParent)
		glow:SetFrameStrata("MEDIUM")
		glow:SetFrameLevel(120)
		glow:EnableMouse(false)
		glow:SetHeight(24)
		local fill = glow:CreateTexture(nil, "OVERLAY")
		fill:SetAllPoints()
		fill:SetColorTexture(1, 0.82, 0, 0.22)
		local line = glow:CreateTexture(nil, "OVERLAY")
		line:SetPoint("BOTTOMLEFT")
		line:SetPoint("BOTTOMRIGHT")
		line:SetHeight(2)
		line:SetColorTexture(1, 0.82, 0, 1)
	end
	if glow.target == f then return end
	glow.target = f
	glow:ClearAllPoints()
	glow:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 0, 0)
	glow:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 0, 0)
	glow:SetScript("OnUpdate", onGlowUpdate)
	glow:Show()
end

-- Test için
function Tab._Glowing() return glow ~= nil and glow:IsShown() end

local function alertTab(f)
	if isOpen(f) then return end
	if blizzardTabsHidden() then
		startGlow(f)
	elseif FCF_StartAlertFlash then
		FCF_StartAlertFlash(f)
	end
end

local function space(f)
	-- EllesmereUI Chat görünen satırları kendi çizer ve aralığı kendi ayarından alır (Line Spacing); gizli
	-- asıl pencerenin aralığını değiştirmek link tıklama yerlerini kaydırırdı.
	if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUIChat") then return end
	ns.Display.ApplySpacing(f)
	spaced[f] = true
end

local waiting = {} -- sekme yokken gelen satırlar; sekme gelince yazılır

function Tab.Add(e)
	local f = Tab.GetFrame()
	if not f then
		waiting[#waiting + 1] = e
		return
	end
	if Tab.IsOwn(f) then space(f) end
	addLine(f, e)
	if not e.self then alertTab(f) end
end

---------------------------------------------------------------------------
-- Sekme takibi: sekme modunda ve bağlantı varken saniyede bir bakılır. FCF_Close'a kanca TAKILMAZ: Blizzard
-- onu girişte, bilgisi henüz gelmemiş pencereler için de çağırır (sekme kapandı sanıp pencereye geçiyorduk)
-- ve kanca Blizzard'ın sohbet koduna taint bulaştırır.
--  - Bu oturumda görülen sekme kaybolduysa kullanıcı kapatmıştır: ayrı pencereye geçilir (geçmişten dolar).
--  - Hiç görülmediyse pencereler henüz yüklenmemiştir: beklenir; gelmezse bu karakterde yok demektir, açılır.
---------------------------------------------------------------------------

local WATCH_EVERY, CLOSED_AFTER, CREATE_AFTER = 1, 2, 10
local watching = false
local missing = 0

-- Kapanan sekmelerin satır aralığını geri al (Blizzard pencereyi yeniden kullanır).
local function releaseSpacing()
	for f in pairs(spaced) do
		if not usable(f:GetID()) then
			spaced[f] = nil
			f:SetSpacing(0)
		end
	end
end

local function watch()
	if ns.db.mode ~= "tab" or not ns.link then
		watching = false
		return
	end
	watching = true
	C_Timer.After(WATCH_EVERY, watch)
	releaseSpacing()
	local f = Tab.GetFrame()
	if f then
		missing = 0
		local first = not seen
		remember(f:GetID()) -- yeniden adlandırılmış olabilir
		for _, e in ipairs(waiting) do addLine(f, e) end
		wipe(waiting)
		if first then Tab.UpdateSwitchButton() end
		return
	end
	missing = missing + 1
	if seen then
		if missing < CLOSED_AFTER then return end
		ns.Print(L.TAB_CLOSED)
	else
		if missing < CREATE_AFTER then return end
		if Tab.CreateOwn() then
			missing = 0
			wipe(waiting) -- yeni sekme geçmişten doldu
			Tab.UpdateSwitchButton()
			return
		end
		ns.Print(L.TAB_FAILED)
	end
	ns.Display.SwitchTo("popout")
end

local function updateWatch()
	if ns.db.mode ~= "tab" then
		seen, missing = false, 0
		wipe(waiting)
		releaseSpacing()
	elseif ns.link and not watching then
		watch()
	end
end
ns.Listen("MODE_CHANGED", updateWatch)
ns.Listen("LINK_CHANGED", updateWatch)

function Tab.Refresh() end

-- Yalnız kendi "Birleşik" sekmemizi temizleyip geçmişten doldurur; kullanıcının kendi sekmesine dokunmaz.
function Tab.Replay(frame)
	if not Tab.IsOwn(frame) then return end
	space(frame)
	frame:Clear()
	ns.HistoryIterate(addLine, frame)
end

ns.Listen("HISTORY_CLEARED", function()
	wipe(waiting)
	local f = ns.db.mode == "tab" and Tab.GetFrame()
	if f then Tab.Replay(f) end
end)

-- Sekmede "Pencereye taşı" düğmesi: seçili sohbet penceresinin sağ üst köşesinde, yalnız sekme modunda.
local switchBtn
local function updateSwitchButton()
	local f = ns.db and ns.db.mode == "tab" and ns.link and Tab.GetFrame()
	if not f then
		if switchBtn then switchBtn:Hide() end
		return
	end
	if not switchBtn then
		switchBtn = ns.Main.Button(f, L.TO_POPOUT, 112, function() ns.Display.SwitchTo("popout") end)
		switchBtn:SetHeight(18)
		switchBtn:SetAlpha(0.45)
		local enter, leave = switchBtn:GetScript("OnEnter"), switchBtn:GetScript("OnLeave")
		switchBtn:SetScript("OnEnter", function(self) self:SetAlpha(1); enter(self) end)
		switchBtn:SetScript("OnLeave", function(self) self:SetAlpha(0.45); leave(self) end)
		switchBtn:SetFrameStrata("HIGH")
	end
	switchBtn:SetParent(f)
	switchBtn:ClearAllPoints()
	switchBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
	switchBtn:Show()
end
Tab.UpdateSwitchButton = updateSwitchButton
ns.Listen("SETTINGS_CHANGED", updateSwitchButton)
ns.Listen("MODE_CHANGED", updateSwitchButton)
ns.Listen("LINK_CHANGED", updateSwitchButton)

-- Test için
function Tab._SwitchButton() return switchBtn end

-- Ayarlar için: { {id=, name=}, ... }
function Tab.List()
	local list = {}
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		if usable(i) then list[#list + 1] = { id = i, name = (GetChatWindowInfo(i)) } end
	end
	return list
end

function Tab.CurrentName()
	local id = ns.db.tabID
	if usable(id) then return (GetChatWindowInfo(id)) end
	return L.NONE
end

---------------------------------------------------------------------------
-- Sekmeden yazma: kendi GuildCircle sekmemiz seçiliyken sohbet kutusuna yazılan düz metin ortak sohbete
-- gider. Blizzard'ın addonlara açtığı "ChatFrame.OnEditBoxPreSendText" olayı kullanılır: metin ortak
-- sohbete gönderilip kutu boşaltılır, böylece Blizzard boş metni hiçbir kanala göndermez.
-- "/" ile başlayan her şey (/s, /g, /w, /cast...) Blizzard'a bırakılır. Kullanıcının kendi seçtiği
-- sekmede (ör. General) kendiliğinden devreye girmez; orada "/gc " yazılınca kutu GuildCircle'a döner ve
-- "/g" gibi, başka bir sohbet türüyle mesaj gönderilene kadar öyle açılır.
---------------------------------------------------------------------------

local armed = setmetatable({}, { __mode = "k" })   -- edit box -> bu açılışta bize mi yazıyor
local slashed = setmetatable({}, { __mode = "k" }) -- edit box -> metin "/" ile başlıyor: gönderme Blizzard'ın
local hooked = setmetatable({}, { __mode = "k" })
local switched = setmetatable({}, { __mode = "k" }) -- edit box -> bu açılışta "/gc " ile bize döndü
local sticky = setmetatable({}, { __mode = "k" })   -- edit box -> sonraki açılışta da bize yazsın
local picked = setmetatable({}, { __mode = "k" })   -- edit box -> bu açılışta başka bir tür seçildi ("/s ", isme tıklama)
local focused = setmetatable({}, { __mode = "k" })

-- Ekranda seçili olan sekme. Dock'taki pencerede SELECTED_CHAT_FRAME'e güvenilmez: onu yalnız sekmeye
-- fareyle tıklamak günceller, FCF_SelectDockFrame (bizim "Sekmeye taşı" geçişimiz) güncellemez.
local function isSelected(f)
	if f.isDocked and FCFDock_GetSelectedWindow and GENERAL_CHAT_DOCK then
		return FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK) == f
	end
	return f == SELECTED_CHAT_FRAME
end

local function ourTabSelected()
	if not (ns.db and ns.db.mode == "tab" and ns.link) then return false end
	local f = Tab.GetFrame()
	return f ~= nil and Tab.IsOwn(f) and isSelected(f)
end

local function active(eb)
	return armed[eb] and not slashed[eb]
end

-- "/" yazılınca başlık bizde kalır; ancak gerçekten başka bir tür seçilince Blizzard'ınki görünür.
local function paintHeader(eb)
	if not armed[eb] or picked[eb] then return end
	local header = eb.GetName and eb:GetName() and _G[eb:GetName() .. "Header"]
	if not header then return end
	local suffix = _G[eb:GetName() .. "HeaderSuffix"]
	if suffix then suffix:Hide() end
	header:SetWidth(0)
	header:SetText(L.TAB_HEADER)
	local r, g, b = ns.Display.Color({ tag = ns.myTag })
	header:SetTextColor(r, g, b)
	eb:SetTextColor(r, g, b)
	eb:SetTextInsets(15 + (header:GetWidth() or 0), 13, 0, 0)
end

local NOT_ARMED_TYPES = { WHISPER = true, BN_WHISPER = true, SMART_WHISPER = true, REPLY = true }
local armedType = setmetatable({}, { __mode = "k" }) -- edit box -> açılıştaki sohbet türü

-- "/gc " yazıldı: kutu GuildCircle'a döner, kalan metin durur.
local function switchToUs(self, text)
	if not ns.link then return false end
	local rest = strmatch(text, "^/[gG][cC][cC]?%s+(.*)$")
	if not rest or strsub(rest, 1, 1) == "/" then return false end
	armed[self], switched[self] = true, true
	slashed[self], picked[self] = nil, nil
	armedType[self] = self.GetChatType and self:GetChatType() or nil
	self:SetText(rest)
	paintHeader(self)
	return true
end

-- "/" silindi ve tür seçilmedi: yazılan yine ortak sohbete gider.
local function backToUs(self)
	if slashed[self] and not picked[self] and focused[self] and strsub(self:GetText() or "", 1, 1) ~= "/" then
		slashed[self] = nil
		paintHeader(self)
	end
end

-- "/" ile başlayan metni Blizzard işler.
local function checkSlash(self)
	if focused[self] and switchToUs(self, self:GetText() or "") then return end
	if not armed[self] or picked[self] then return end
	if strsub(self:GetText() or "", 1, 1) == "/" then
		slashed[self] = true
	elseif slashed[self] then
		-- Blizzard "/s "yi işlerken de metin boşalır, başlık hemen ardından değişir: bir kare sonra bak.
		C_Timer.After(0, function() backToUs(self) end)
	end
end

local function hookBox(eb)
	if hooked[eb] then return end
	hooked[eb] = true
	if eb.UpdateHeader then
		hooksecurefunc(eb, "UpdateHeader", function(self)
			-- Sohbet türü başka yoldan değiştiyse (ör. isme tıklayıp fısıltı) Blizzard'a bırak.
			if armed[self] and self.GetChatType and self:GetChatType() ~= armedType[self] then slashed[self], picked[self] = true, true end
			-- Blizzard "/s " gibi bir türü işleyince önce metni, sonra başlığı değiştirir.
			if focused[self] and slashed[self] and strsub(self:GetText() or "", 1, 1) ~= "/" then picked[self] = true end
			paintHeader(self)
		end)
	end
	-- OnChar, Blizzard "/g " ile türü değiştirmeden önce "/" karakterini görür; yapıştırma için OnTextChanged.
	eb:HookScript("OnChar", checkSlash)
	eb:HookScript("OnTextChanged", checkSlash)
end

local function onFocus(_, eb)
	if not eb then return end
	hookBox(eb)
	focused[eb] = true
	-- Yarım kalan mesaja dönüldü (kutu açıkken başka yere tıklanmıştı).
	if switched[eb] and active(eb) and ns.link and (eb:GetText() or "") ~= "" then return paintHeader(eb) end
	switched[eb], picked[eb] = nil, nil
	-- Fısıltı (isme tıklama, R ile yanıt) ya da tek seferlik başka bir tür açıldıysa Blizzard'a bırak.
	local ctype = eb.GetChatType and eb:GetChatType() or nil
	local usual = eb.GetStickyType and eb:GetStickyType() or ctype
	local plain = ctype == usual and not NOT_ARMED_TYPES[ctype or ""]
	armed[eb] = (plain and (ourTabSelected() or (sticky[eb] and ns.link ~= nil))) or nil
	slashed[eb] = nil
	armedType[eb] = ctype
	if armed[eb] then
		checkSlash(eb)
		paintHeader(eb)
	end
end

local function onPreSend(_, eb)
	if not eb then return end
	local text = eb:GetText()
	if not active(eb) then
		-- Başka bir türle yazıldı: kutu artık onunla açılır. Blizzard'ın hatırlamadığı türler (ör. /y) saymaz.
		if sticky[eb] and (picked[eb] or (text and strfind(text, "%S"))) then
			local info = ChatTypeInfo and ChatTypeInfo[eb:GetChatType()]
			if not info or info.sticky == 1 then sticky[eb] = nil end
		end
		return
	end
	if switched[eb] then sticky[eb] = true end
	if not text or not strfind(text, "%S") then return end
	eb:SetText("")
	local ok, why = ns.SendChat(text)
	if ok then
		eb:AddHistoryLine(text)
	elseif why == "rate" then
		-- Metin kaybolmasın: kutuyu aynı metinle yeniden aç.
		local f = eb.chatFrame or Tab.GetFrame()
		C_Timer.After(0, function()
			if ChatFrameUtil and ChatFrameUtil.OpenChat then ChatFrameUtil.OpenChat(text, f) end
		end)
	else
		sticky[eb] = nil
	end
end

if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("ChatFrame.OnEditBoxFocusGained", onFocus, Tab)
	EventRegistry:RegisterCallback("ChatFrame.OnEditBoxPreSendText", onPreSend, Tab)
	EventRegistry:RegisterCallback("ChatFrame.OnEditBoxFocusLost", function(_, eb) if eb then focused[eb] = nil end end, Tab)
end
