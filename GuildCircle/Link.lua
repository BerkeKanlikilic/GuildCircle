-- Link: davet anahtarı ("GCLINK1:<base64>"), oluşturma/katılma/gösterme pencereleri.
--
-- Anahtarın içi (base64 öncesi):  <sağlama>\n1\n<kanal>\n<şifre>\n<guild adı>\t<etiket>\n...
-- Sağlama, yükün geri kalanının özetidir: eksik/bozuk kopyalanan anahtar anlaşılır hata verir.
local _, ns = ...
local L = ns.L

local strbyte, strchar, strsub, strmatch, strgsub, strgmatch, strfind, strupper, format =
	string.byte, string.char, string.sub, string.match, string.gsub, string.gmatch, string.find, string.upper,
	string.format
local tconcat, floor, random = table.concat, math.floor, math.random

local Link = {}
ns.Link = Link

local KEY_PREFIX = "GCLINK1:"
local FORMAT_VERSION = "1"
local MAX_TAG_BYTES = 8
Link.TEST_TAG = "TEST"

---------------------------------------------------------------------------
-- Özet (Roster da kullanır): 32 bit, 8 hex karakter
---------------------------------------------------------------------------

function ns.Hash(s)
	local h1, h2 = 5381, 2166136
	for i = 1, #s do
		local b = strbyte(s, i)
		h1 = (h1 * 33 + b) % 4294967296
		h2 = (h2 * 31 + b * 7) % 4294967296
	end
	return format("%08x%04x", h1, h2 % 65536)
end

---------------------------------------------------------------------------
-- Base64
---------------------------------------------------------------------------

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64V = {}
for i = 1, 64 do B64V[strbyte(B64, i)] = i - 1 end

local function b64char(v) return strsub(B64, v + 1, v + 1) end

local function b64encode(s)
	local out, n = {}, 0
	for i = 1, #s, 3 do
		local a, b, c = strbyte(s, i, i + 2)
		local v = a * 65536 + (b or 0) * 256 + (c or 0)
		n = n + 1
		out[n] = b64char(floor(v / 262144) % 64) .. b64char(floor(v / 4096) % 64)
			.. (b and b64char(floor(v / 64) % 64) or "=") .. (c and b64char(v % 64) or "=")
	end
	return tconcat(out)
end

local function b64decode(s)
	if #s == 0 or #s % 4 ~= 0 then return nil end
	local out, n = {}, 0
	for i = 1, #s, 4 do
		local c1, c2, c3, c4 = strbyte(s, i, i + 3)
		local v1, v2 = B64V[c1], B64V[c2]
		local pad3, pad4 = c3 == 61, c4 == 61
		local v3 = pad3 and 0 or B64V[c3]
		local v4 = pad4 and 0 or B64V[c4]
		if not v1 or not v2 or not v3 or not v4 or (pad3 and not pad4) then return nil end
		if (pad3 or pad4) and i + 3 < #s then return nil end
		local v = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
		n = n + 1
		local b1, b2, b3 = floor(v / 65536) % 256, floor(v / 256) % 256, v % 256
		if pad3 then
			out[n] = strchar(b1)
		elseif pad4 then
			out[n] = strchar(b1, b2)
		else
			out[n] = strchar(b1, b2, b3)
		end
	end
	return tconcat(out)
end

Link.b64encode, Link.b64decode = b64encode, b64decode

---------------------------------------------------------------------------
-- Anahtar
---------------------------------------------------------------------------

local function trim(s) return (strgsub(s, "^%s+", ""):gsub("%s+$", "")) end

local function validTag(tag)
	return #tag >= 1 and #tag <= MAX_TAG_BYTES and not strfind(tag, "[|,=%c%s]")
end

local function validName(name)
	return #name >= 1 and #name <= 48 and not strfind(name, "[|%c]")
end

-- guilds: { {name=, tag=}, ... } -> hata metni ya da nil
local function validateGuilds(guilds)
	if #guilds < 1 or #guilds > 10 then return L.LINK_BAD_GUILDS end
	local tags, names = {}, {}
	for _, g in ipairs(guilds) do
		if not validName(g.name) or not validTag(g.tag) or tags[g.tag] or names[g.name] then
			return L.LINK_BAD_GUILDS
		end
		tags[g.tag], names[g.name] = true, true
	end
	return nil
end

-- Guild renkleri: ilk satır (kendi guildin) oyundaki guild sohbeti rengi; diğerleri koyu sohbet
-- zemininde okunur açık tonlar, satır sırasıyla. Yeşile yakın tonlar listenin sonunda.
local PALETTE = {
	{ 0.25, 1.00, 0.25 }, -- guild sohbeti yeşili (ChatTypeInfo yoksa)
	{ 0.55, 0.85, 1.00 }, -- açık mavi
	{ 1.00, 0.70, 0.40 }, -- turuncu
	{ 0.94, 0.55, 0.85 }, -- pembe
	{ 1.00, 0.88, 0.40 }, -- sarı
	{ 0.70, 0.60, 1.00 }, -- mor
	{ 1.00, 0.55, 0.55 }, -- somon
	{ 0.85, 0.70, 0.55 }, -- ten
	{ 0.80, 0.80, 0.80 }, -- gri
	{ 0.40, 0.90, 0.85 }, -- turkuaz
}

function Link.DefaultColor(i)
	if i == 1 then
		-- Oyuncunun kendi guild sohbeti rengi (sohbet ayarlarından değiştirmiş olabilir).
		local info = ChatTypeInfo and ChatTypeInfo.GUILD
		if info and info.r then return { r = info.r, g = info.g, b = info.b } end
	end
	local c = PALETTE[((i - 1) % #PALETTE) + 1]
	return { r = c[1], g = c[2], b = c[3] }
end

local function colorToHex(c)
	local function byte(v) return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5) end
	return format("%02x%02x%02x", byte(c.r), byte(c.g), byte(c.b))
end

local function hexToColor(h)
	if not h or not strmatch(h, "^%x%x%x%x%x%x$") then return nil end
	return {
		r = tonumber(strsub(h, 1, 2), 16) / 255,
		g = tonumber(strsub(h, 3, 4), 16) / 255,
		b = tonumber(strsub(h, 5, 6), 16) / 255,
	}
end

local function makeLink(channel, password, guilds, canonical)
	local link = { channel = channel, password = password, guilds = guilds, byTag = {}, byName = {}, canonical = canonical }
	for _, g in ipairs(guilds) do
		link.byTag[g.tag] = g
		link.byName[g.name] = g
	end
	return link
end

function Link.Encode(channel, password, guilds)
	local lines = { FORMAT_VERSION, channel, password }
	-- Satır: ad <TAB> etiket [<TAB> rrggbb]. Renk isteğe bağlı; renksiz eski anahtarlar da geçerli.
	for _, g in ipairs(guilds) do
		local line = g.name .. "\t" .. g.tag
		if g.color then line = line .. "\t" .. colorToHex(g.color) end
		lines[#lines + 1] = line
	end
	local payload = tconcat(lines, "\n")
	return KEY_PREFIX .. b64encode(ns.Hash(payload) .. "\n" .. payload)
end

-- Döndürür: link | nil, hata metni
function Link.Decode(str)
	if type(str) ~= "string" then return nil, L.LINK_EMPTY end
	str = strgsub(str, "%s", "")
	if str == "" then return nil, L.LINK_EMPTY end
	local ver, data = strmatch(str, "^GCLINK(%d+):(.*)$")
	if not ver then return nil, L.LINK_NOT_KEY end
	ver = tonumber(ver)
	if ver > 1 then return nil, L.LINK_NEWER end
	if ver < 1 then return nil, L.LINK_OLDER end
	local raw = b64decode(data)
	if not raw then return nil, L.LINK_CORRUPT end
	local sum, payload = strmatch(raw, "^(%x+)\n(.*)$")
	if not sum or ns.Hash(payload) ~= sum then return nil, L.LINK_CORRUPT end
	local lines = {}
	for line in strgmatch(payload .. "\n", "(.-)\n") do lines[#lines + 1] = line end
	if lines[1] ~= FORMAT_VERSION then
		return nil, (tonumber(lines[1]) or 0) > 1 and L.LINK_NEWER or L.LINK_CORRUPT
	end
	local channel, password = lines[2], lines[3]
	if not channel or not strmatch(channel, "^gc%w+$") or not password or password == "" then
		return nil, L.LINK_CORRUPT
	end
	local guilds = {}
	for i = 4, #lines do
		local name, tag, rest = strmatch(lines[i], "^([^\t]+)\t([^\t]+)(.*)$")
		if not name then return nil, L.LINK_CORRUPT end
		local color
		if rest ~= "" then
			color = hexToColor(strmatch(rest, "^\t(%x+)$"))
			if not color then return nil, L.LINK_CORRUPT end
		end
		guilds[#guilds + 1] = { name = name, tag = tag, color = color }
	end
	local err = validateGuilds(guilds)
	if err then return nil, err end
	return makeLink(channel, password, guilds, KEY_PREFIX .. data)
end

function Link.Describe(link)
	local parts = {}
	for i, g in ipairs(link.guilds) do parts[i] = format("%s [%s]", g.name, g.tag) end
	return tconcat(parts, ", ")
end

-- Metni guildin renginde boyar (renk yoksa olduğu gibi).
function Link.Paint(g, text)
	if not g.color then return text end
	return "|cff" .. colorToHex(g.color) .. text .. "|r"
end

function Link.DescribeColored(link)
	local parts = {}
	for i, g in ipairs(link.guilds) do parts[i] = Link.Paint(g, format("%s [%s]", g.name, g.tag)) end
	return tconcat(parts, ", ")
end

local ALNUM = "abcdefghijklmnopqrstuvwxyz0123456789"
local function randomString(n)
	local t = {}
	for i = 1, n do
		local k = random(1, #ALNUM)
		t[i] = strsub(ALNUM, k, k)
	end
	return tconcat(t)
end

-- Guild adından kısa etiket önerisi (kelimelerin baş harfleri).
function Link.SuggestTag(name)
	local tag = ""
	for word in strgmatch(name or "", "%S+") do
		local c = strmatch(word, "^%a")
		if c then tag = tag .. strupper(c) end
		if #tag >= 4 then break end
	end
	if #tag < 2 then tag = strupper(strsub(strgsub(name or "", "[^%a]", ""), 1, 3)) end
	return tag ~= "" and tag or "G1"
end

-- "Guild Adı=ETİKET" satırlarından anahtar üretir. Döndürür: anahtar | nil, hata
function Link.CreateFromText(text)
	local guilds = {}
	for line in strgmatch((text or "") .. "\n", "(.-)\n") do
		line = trim(line)
		if line ~= "" then
			local name, tag = strmatch(line, "^(.-)%s*=%s*([^=]-)$")
			if not name then return nil, L.LINK_BAD_GUILDS end
			guilds[#guilds + 1] = { name = trim(name), tag = trim(tag) }
		end
	end
	return Link.CreateFromGuilds(guilds)
end

-- guilds: { {name=, tag=}, ... } (ilki kendi guildin). Döndürür: anahtar | nil, hata
function Link.CreateFromGuilds(guilds)
	local err = validateGuilds(guilds)
	if err then return nil, err end
	return Link.Encode("gc" .. randomString(8), randomString(10), guilds)
end

-- Listede olmayan bir etiket önerisi.
function Link.UniqueTag(name, taken)
	local base = Link.SuggestTag(name)
	local tag, n = base, 1
	while taken[tag] do
		n = n + 1
		tag = strsub(base, 1, MAX_TAG_BYTES - 1) .. n
	end
	return tag
end

function Link.TestLink()
	local myGuild = IsInGuild() and GetGuildInfo("player") or nil
	local mine = myGuild or "Benim Guild"
	local myTag = Link.SuggestTag(mine)
	if myTag == Link.TEST_TAG then myTag = "BEN" end
	local link = makeLink("gctestloop", "test", {
		{ name = mine, tag = myTag },
		{ name = L.TEST_GUILD, tag = Link.TEST_TAG },
	}, nil)
	link.isTest = true
	return link
end

---------------------------------------------------------------------------
-- Pencereler Main.lua'da; eski adlar oraya yönlenir.
---------------------------------------------------------------------------

function Link.ShowKey() ns.Main.Show("linked") end
function Link.ShowCreate() ns.Main.Show("create") end
function Link.ShowJoin() ns.Main.Show("join") end
