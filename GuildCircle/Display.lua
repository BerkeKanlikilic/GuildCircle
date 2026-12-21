-- Display: satır biçimi ve seçili görüntüleyiciye yönlendirme (Tab ya da PopOut).
local _, ns = ...
local L = ns.L

local format = string.format
local floor = math.floor

local D = {}
ns.Display = D

local classHex = {}

local function classColor(classID)
	if not classID or classID == 0 then return nil end
	local c = classHex[classID]
	if c ~= nil then return c or nil end
	local ok, _, file = pcall(GetClassInfo, classID)
	local col = ok and file and ((C_ClassColor and C_ClassColor.GetClassColor(file)) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[file]))
	if col then
		c = col.GenerateHexColor and col:GenerateHexColor()
			or format("ff%02x%02x%02x", floor(col.r * 255), floor(col.g * 255), floor(col.b * 255))
	end
	classHex[classID] = c or false
	return c
end

-- Blizzard'ın sohbet zaman damgası ayarına uyar.
local function timestampFormat()
	if ChatFrameUtil and ChatFrameUtil.GetTimestampFormat then return ChatFrameUtil.GetTimestampFormat() end
	if GetChatTimestampFormat then return GetChatTimestampFormat() end
	return CHAT_TIMESTAMP_FORMAT
end

local betterDate = (TimeUtil and TimeUtil.BetterDate) or BetterDate or date

function D.Format(e)
	local shown = (ns.db.fullNames and e.full) or e.key
	local target = e.sender or e.key
	local c = classColor(e.class)
	local name
	if c then
		name = format("|c%s|Hplayer:%s|h[%s]|h|r", c, target, shown)
	else
		name = format("|Hplayer:%s|h[%s]|h", target, shown)
	end
	if e.role == "L" then
		name = name .. " |cffffd100[" .. L.ROLE_LEADER .. "]|r"
	elseif e.role == "O" then
		name = name .. " |cffc0c0c0[" .. L.ROLE_OFFICER .. "]|r"
	end
	local ts = timestampFormat()
	if ts then
		return format("%s[%s] %s: %s", betterDate(ts, e.time), e.tag, name, e.text)
	end
	return format("[%s] %s: %s", e.tag, name, e.text)
end

-- Satır arası boşluk: bazı sohbet fontlarında satırlar birbirine değiyor. Yalnız değiştiyse uygulanır.
function D.ApplySpacing(smf)
	if not smf.SetSpacing then return end
	local _, size = smf:GetFont()
	local want = floor((size or 14) * 0.3 + 0.5)
	if smf:GetSpacing() ~= want then smf:SetSpacing(want) end
end

-- Satır rengi: anahtarda guildin rengi varsa o, yoksa ayarlardaki varsayılan renk.
function D.Color(e)
	local link = ns.link
	local g = e and link and link.byTag[e.tag]
	local c = (g and g.color) or ns.db.color
	return c.r, c.g, c.b
end

-- Görüntüleyiciler: Add(e) yeni satır, Refresh() ayar değişince baştan çiz.
local function current()
	return ns.db.mode == "tab" and ns.Tab or ns.PopOut
end

ns.Listen("CHAT", function(e)
	current().Add(e)
end)

function D.SettingsChanged()
	ns.PopOut.Refresh()
end

-- Görünüme geç ve öne getir. Ayrı pencere: pencereyi açar. Sekme: pencereyi kapatır, sekmeyi seçer;
-- sekme bizim "Birleşik" sekmemizse ayrı pencere modundayken kaçan satırlar için geçmişten yeniden doldurulur.
function D.SwitchTo(mode)
	local changed = ns.db.mode ~= mode
	if mode == "tab" then
		-- Kullanıcı sekmeyi istedi: seçili sekme yoksa (kapatılmış olabilir) "Birleşik" yeniden açılır.
		local f = ns.Tab.GetFrame()
		local fresh = false
		if not f then
			f = ns.Tab.CreateOwn()
			fresh = true
		end
		if not f then
			ns.Print(L.TAB_FAILED)
			if ns.db.mode ~= "popout" then D.SetMode("popout") end
			ns.PopOut.Show()
			ns.Signal("MODE_CHANGED", "popout")
			return
		end
		ns.PopOut.Hide()
		D.SetMode("tab")
		if changed or fresh then ns.Tab.Replay(f) end
		if f and FCF_SelectDockFrame and f ~= DEFAULT_CHAT_FRAME then FCF_SelectDockFrame(f) end
	else
		local tabFrame = ns.db.mode == "tab" and ns.Tab.GetFrame()
		D.SetMode("popout")
		ns.PopOut.Show()
		-- Kendi açtığımız sekmeyi kapat (sağ tık > Close Window ile aynı); kullanıcının kendi sekmesine dokunma.
		if tabFrame and ns.Tab.IsOwn(tabFrame) and FCF_Close then FCF_Close(tabFrame) end
	end
	ns.Signal("MODE_CHANGED", mode)
end

function D.SetMode(mode)
	if ns.db.mode == mode then return end
	ns.db.mode = mode
	if mode == "tab" then
		ns.Tab.Ensure()
	end
	ns.Signal("SETTINGS_CHANGED")
end
