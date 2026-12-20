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

local function addLine(frame, e)
	frame:AddMessage(ns.Display.Format(e), ns.Display.Color(e))
end

function Tab.GetFrame()
	local id = ns.db.tabID
	if usable(id) then return _G["ChatFrame" .. id] end
	return nil
end

-- Sekme adı yalnız ASCII: sohbet sekmesi Blizzard fontuyla çizilir, Türkçe harfleri kutu gösterir.
-- Eski sürümün açtığı "Birleşik" sekmesi de bizim sayılır ve yeni adla değiştirilir.
local LEGACY_NAMES = { ["Birleşik"] = true, ["Ortak"] = true, ["GuildBridge"] = true }

local function isOwnName(name)
	return name == L.TAB_NAME or (name ~= nil and LEGACY_NAMES[name] == true)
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
			ns.db.tabID, ns.db.tabCreated = i, true
			return f
		end
	end
	if not FCF_OpenNewWindow then return nil end
	local frame, idx = FCF_OpenNewWindow(L.TAB_NAME, true)
	if not frame then return nil end
	ns.db.tabID = idx or frame:GetID()
	ns.db.tabCreated = true
	ns.HistoryIterate(addLine, frame)
	return frame
end

-- Sekme modunda yazılacak pencere: seçili olan; yoksa (yalnız ilk kez) kendi sekmemiz. Döndürür: pencere | nil
function Tab.Ensure()
	local f = Tab.GetFrame()
	if f then return f end
	if not ns.db.tabCreated then return Tab.CreateOwn() end
	return nil
end

-- Sekme kapatıldı (ya da artık yok): ortak sohbet ayrı pencereye geçer. Pencere açılınca geçmişten
-- doldurulduğu için o an gelen mesaj da kaybolmaz.
local function fallBackToPopOut()
	if ns.db.mode ~= "tab" then return end
	ns.Print(L.TAB_CLOSED)
	ns.Display.SwitchTo("popout")
end

function Tab.Select(id)
	ns.db.tabID = id
	ns.Signal("SETTINGS_CHANGED")
end

function Tab.Add(e)
	local f = Tab.Ensure()
	if f then addLine(f, e) else fallBackToPopOut() end
end

-- Kullanıcı sekmeyi kapattığında beklemeden pencereye geç.
hooksecurefunc("FCF_Close", function(frame, fallback)
	local f = fallback or frame
	if not f or f == DEFAULT_CHAT_FRAME or ns.db.mode ~= "tab" then return end
	if f == _G["ChatFrame" .. (ns.db.tabID or 0)] then fallBackToPopOut() end
end)

function Tab.Refresh() end

-- Yalnız kendi "Birleşik" sekmemizi temizleyip geçmişten doldurur; kullanıcının kendi sekmesine dokunmaz.
function Tab.Replay(frame)
	if not Tab.IsOwn(frame) then return end
	frame:Clear()
	ns.HistoryIterate(addLine, frame)
end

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
-- sekmede (ör. General) devreye girmez.
---------------------------------------------------------------------------

local armed = setmetatable({}, { __mode = "k" })   -- edit box -> bu açılışta bize mi yazıyor
local slashed = setmetatable({}, { __mode = "k" }) -- edit box -> bu açılışta "/" yazıldı mı
local hooked = setmetatable({}, { __mode = "k" })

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

local function paintHeader(eb)
	if not active(eb) then return end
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

-- "/" ile başlayan metin: Blizzard'a bırak ve onun başlığını geri getir.
local function checkSlash(self)
	if armed[self] and not slashed[self] then
		local text = self:GetText()
		if text and strsub(text, 1, 1) == "/" then
			slashed[self] = true
			if self.UpdateHeader then self:UpdateHeader() end
		end
	end
end

local function hookBox(eb)
	if hooked[eb] then return end
	hooked[eb] = true
	if eb.UpdateHeader then
		hooksecurefunc(eb, "UpdateHeader", function(self)
			-- Sohbet türü başka yoldan değiştiyse (ör. isme tıklayıp fısıltı) Blizzard'a bırak.
			if armed[self] and self.GetChatType and self:GetChatType() ~= armedType[self] then slashed[self] = true end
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
	-- Fısıltı (isme tıklama, R ile yanıt) ya da tek seferlik başka bir tür açıldıysa Blizzard'a bırak.
	local ctype = eb.GetChatType and eb:GetChatType() or nil
	local sticky = eb.GetStickyType and eb:GetStickyType() or ctype
	local plain = ctype == sticky and not NOT_ARMED_TYPES[ctype or ""]
	armed[eb] = (plain and ourTabSelected()) or nil
	slashed[eb] = nil
	armedType[eb] = ctype
	if armed[eb] then
		checkSlash(eb)
		paintHeader(eb)
	end
end

local function onPreSend(_, eb)
	if not eb or not active(eb) then return end
	local text = eb:GetText()
	if not text or not strfind(text, "%S") then return end
	eb:SetText("")
	local ok, why = ns.SendChat(text)
	if ok then
		eb:AddHistoryLine(text)
	elseif why == "rate" then
		-- Metin kaybolmasın: kutuyu aynı metinle yeniden aç.
		local f = Tab.GetFrame()
		C_Timer.After(0, function()
			if ChatFrameUtil and ChatFrameUtil.OpenChat then ChatFrameUtil.OpenChat(text, f) end
		end)
	end
end

if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("ChatFrame.OnEditBoxFocusGained", onFocus, Tab)
	EventRegistry:RegisterCallback("ChatFrame.OnEditBoxPreSendText", onPreSend, Tab)
end
