-- CraftProfit :: CraftChain
-- Craft / Craft Chain tabs in the recipe details of the profession window.
--
--   * Craft is the default view (the window always opens on it). Craft Chain keeps Blizzard's window (icon, name,
--     description, border, art, Track Recipe, Create buttons) and covers only the area from "Reagents:" down with
--     a frame of CraftProfit's own: nothing of the game's is written to, moved or hidden.
--   * The tree follows every reagent that can be crafted, down to what is bought. Each line has what it costs to
--     buy and to craft (the cheaper in green). Lines where crafting wins start open. A slot that takes several
--     items uses the cheapest. A recipe that needs its own product further down is shown as a "loop".
--   * Craftable means: a recipe this character knows, or one another character of the account knows in a
--     profession ticked under Options > Other Professions to Include. The "Craft reagents I can make" setting
--     does not apply here: crafting is always considered.
--   * The "how many to make" box counts the items wanted. At every level the need is rounded up to whole crafts
--     (5 Bronze Bars from a recipe making 2 is 3 crafts: 3 Copper Bars and 3 Tin Bars), and what is made beyond
--     the need is listed as left over.
--
-- Saved data (account-wide, CraftProfitDB; packed in Core.lua):
--   recipeProf[recipeID] = professionID   which profession a recipe belongs to
--   charProfs[charKey]   = { [professionID] = true }   each character's professions
--   profNames[professionID] = name        as the client named it
-- Recorded at login and whenever a profession window is opened.

local _, CP = ...
local Chain = {}
CP.Chain = Chain

local C = CP.COLORS
local EPS = 1e-6
local MAX_DEPTH = 12

Chain.tab = "craft"    -- "craft" | "chain"
Chain.wanted = 1       -- items wanted (the box), reset to 1 when another recipe is picked
Chain.expanded = {}    -- path key -> true / false: lines opened or closed by a click (default: open where crafting wins)

---------------------------------------------------------------------------
-- Professions
---------------------------------------------------------------------------

-- The crafting professions, by skill line.
Chain.PROFESSIONS = {
	{ 171, "Alchemy" }, { 164, "Blacksmithing" }, { 185, "Cooking" }, { 333, "Enchanting" }, { 202, "Engineering" },
	{ 129, "First Aid" }, { 773, "Inscription" }, { 755, "Jewelcrafting" }, { 165, "Leatherworking" }, { 186, "Mining" },
	{ 197, "Tailoring" },
}
local DEFAULT_NAME, DEFAULT_BY_NAME = {}, {}
for _, p in ipairs(Chain.PROFESSIONS) do
	DEFAULT_NAME[p[1]] = p[2]
	DEFAULT_BY_NAME[p[2]:lower()] = p[1]
end
-- gathering and secondary skills with no recipes: never offered
local NOT_CRAFTING = { [182] = true, [393] = true, [356] = true, [794] = true, [633] = true }
local NOT_CRAFTING_NAMES = { herbalism = true, skinning = true, fishing = true, archaeology = true, lockpicking = true }

local function DB(name)
	if not CP.db then return {} end
	CP.db[name] = CP.db[name] or {}
	return CP.db[name]
end

local function Call(fn, ...)
	if type(fn) ~= "function" then return false end
	return pcall(fn, ...)
end

-- One ID per profession: the default list's ID when the client's name for it is one of those names.
function Chain:Canon(id, name)
	if id and DEFAULT_NAME[id] then return id end
	if type(name) == "string" then
		local d = DEFAULT_BY_NAME[name:lower()]
		if d then return d end
		for known, n in pairs(DB("profNames")) do
			if type(n) == "string" and n:lower() == name:lower() then return known end
		end
	end
	return id
end

function Chain:ProfName(id)
	return DB("profNames")[id] or DEFAULT_NAME[id] or ("Profession " .. tostring(id))
end

local function IsCrafting(id, name)
	if NOT_CRAFTING[id] then return false end
	if type(name) == "string" and NOT_CRAFTING_NAMES[name:lower()] then return false end
	return true
end

-- The professions the options offer: the crafting ones, then any other one seen on the account, by name.
function Chain:ProfessionList()
	local out, seen = {}, {}
	for _, p in ipairs(self.PROFESSIONS) do
		out[#out + 1] = { p[1], DB("profNames")[p[1]] or p[2] }
		seen[p[1]] = true
	end
	local extra = {}
	for id, name in pairs(DB("profNames")) do
		if not seen[id] and IsCrafting(id, name) then extra[#extra + 1] = { id, name } end
	end
	table.sort(extra, function(a, b) return tostring(a[2]) < tostring(b[2]) end)
	for _, p in ipairs(extra) do out[#out + 1] = p end
	return out
end

function Chain:Ticked(id)
	local set = CP.settings and CP.settings.chainProfs
	return type(set) == "table" and set[id] == true
end

function Chain:SetTicked(id, on)
	if type(CP.settings.chainProfs) ~= "table" then CP.settings.chainProfs = {} end
	CP.settings.chainProfs[id] = on and true or false -- false: unticked by the player, stays unticked
	CP:SetSetting("chainProfs", CP.settings.chainProfs)
end

-- A character's own professions are ticked when they log in, unless the player unticked them.
local function AutoTick(id)
	if not (CP.settings and id) then return false end
	if type(CP.settings.chainProfs) ~= "table" then CP.settings.chainProfs = {} end
	if CP.settings.chainProfs[id] == nil then
		CP.settings.chainProfs[id] = true
		return true
	end
	return false
end

local function CharName(key)
	return (type(key) == "string" and key:match("^(.-)%-")) or tostring(key)
end

-- The characters seen with a profession, this one first: their profession list, or recipes of it they know.
function Chain:CharsWith(id)
	local me = CP:GetCharKey()
	local set = {}
	for char, profs in pairs(DB("charProfs")) do
		if profs[id] then set[char] = true end
	end
	local rp = DB("recipeProf")
	for char, learned in pairs(DB("learned")) do
		if not set[char] then
			for rid in pairs(learned) do
				if rp[rid] == id then set[char] = true break end
			end
		end
	end
	local list = {}
	for char in pairs(set) do list[#list + 1] = char end
	table.sort(list, function(a, b)
		if (a == me) ~= (b == me) then return a == me end
		return a < b
	end)
	return list, me
end

function Chain:CharsText(id, maxLen)
	local list = self:CharsWith(id)
	if #list == 0 then return "no character seen with it" end
	local names = {}
	for _, char in ipairs(list) do names[#names + 1] = CharName(char) end
	local text = table.concat(names, ", ")
	if maxLen and #text > maxLen then text = text:sub(1, maxLen - 3) .. "..." end
	return text
end

function Chain:CharsTooltip(id)
	local list, me = self:CharsWith(id)
	local lines = { { " " } }
	if #list == 0 then
		lines[#lines + 1] = { "None of your characters has been seen with it yet. Log in on them, or open the profession there, once.", 0.6, 0.6, 0.6 }
		return lines
	end
	lines[#lines + 1] = { "Characters with " .. self:ProfName(id) .. ":", 1, 0.82, 0 }
	for _, char in ipairs(list) do
		lines[#lines + 1] = { char:gsub("%-", " - ", 1) .. (char == me and "  (this character)" or ""), 1, 1, 1 }
	end
	return lines
end

-- The profession a recipe belongs to: as recorded, else as the client says (kept), nil when unknown.
local unknownProf = {}
function Chain:RecipeProf(recipeID)
	local rp = DB("recipeProf")
	if rp[recipeID] then return rp[recipeID] end
	if unknownProf[recipeID] then return nil end
	local T = C_TradeSkillUI
	local ok, line, name, parent = Call(T and T.GetTradeSkillLineForRecipe, recipeID)
	local id = ok and ((parent and parent ~= 0) and parent or line) or nil
	if id and id ~= 0 then
		id = self:Canon(id, parent and parent ~= 0 and nil or name)
		rp[recipeID] = id
		return id
	end
	unknownProf[recipeID] = true
	return nil
end

-- This character's professions from the skill list (at login and when skills change).
function Chain:RecordOwnProfessions()
	if not CP.db then return end
	local found, names = {}, {}
	if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
		pcall(function()
			for _, index in ipairs({ GetProfessions() }) do
				if index then
					local name, _, _, _, _, _, line = GetProfessionInfo(index)
					local id = self:Canon(line, name)
					if id and IsCrafting(id, name) then
						found[#found + 1] = id
						if name then names[id] = name end
					end
				end
			end
		end)
	elseif type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
		pcall(function()
			for i = 1, GetNumSkillLines() do
				local name, header = GetSkillLineInfo(i)
				local id = not header and type(name) == "string" and self:Canon(nil, name) or nil
				if id and IsCrafting(id, name) then
					found[#found + 1] = id
					names[id] = name
				end
			end
		end)
	end
	if #found == 0 then return end -- nothing readable yet: keep what was recorded
	local me = CP:GetCharKey()
	local set = {}
	local changed = false
	for _, id in ipairs(found) do
		set[id] = true
		if AutoTick(id) then changed = true end
	end
	local old = DB("charProfs")[me] or {}
	for id in pairs(set) do if not old[id] then changed = true end end
	for id in pairs(old) do if not set[id] then changed = true end end
	DB("charProfs")[me] = set
	for id, name in pairs(names) do
		if DB("profNames")[id] ~= name then DB("profNames")[id] = name changed = true end
	end
	if changed then CP:Fire("PROFESSIONS_UPDATED") end
end

-- The open profession window: its profession, and which profession each learned recipe in it belongs to.
function Chain:RecordOpenProfession()
	local T = C_TradeSkillUI
	if not (CP.db and T and T.GetBaseProfessionInfo and T.GetAllRecipeIDs) then return end
	for _, check in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting", "IsDataSourceChanging" }) do
		local ok, yes = Call(T[check])
		if ok and yes then return end
	end
	local ok, base = Call(T.GetBaseProfessionInfo)
	if not (ok and type(base) == "table" and base.professionID and base.professionID ~= 0) then return end
	local raw = base.professionID
	local id = self:Canon(raw, base.professionName)
	local changed = false
	if base.professionName and DB("profNames")[id] ~= base.professionName then
		DB("profNames")[id] = base.professionName
		changed = true
	end
	local me = CP:GetCharKey()
	local profs = DB("charProfs")
	profs[me] = profs[me] or {}
	if not profs[me][id] then profs[me][id] = true changed = true end
	if AutoTick(id) then changed = true end
	local ok2, ids = Call(T.GetAllRecipeIDs)
	if ok2 and type(ids) == "table" then
		local rp = DB("recipeProf")
		for _, rid in ipairs(ids) do
			if rp[rid] ~= id then
				local okI, info = Call(T.GetRecipeInfo, rid)
				if okI and type(info) == "table" and info.learned then
					-- not one of another profession's recipes the window still lists while it switches
					local okL, line, _, parent = Call(T.GetTradeSkillLineForRecipe, rid)
					if not (okL and line) or line == raw or parent == raw then
						rp[rid] = id
						unknownProf[rid] = nil
						changed = true
					end
				end
			end
		end
	end
	if changed then CP:Fire("PROFESSIONS_UPDATED") end
end

---------------------------------------------------------------------------
-- Who can craft what
---------------------------------------------------------------------------

local makers -- itemID -> { { recipeID, chars = { charKey, ... } }, ..., chars = all of them }

function Chain:Invalidate()
	makers = nil
end

function Chain:Makers()
	if makers then return makers end
	makers = {}
	local me = CP:GetCharKey()
	local cache = DB("recipeCache")
	local byRecipe = {}
	local function Add(rid, char, out)
		out = out or (cache[rid] and cache[rid].o)
		if not out then return end
		local list = makers[out]
		if not list then
			list = { chars = {}, charSet = {} }
			makers[out] = list
		end
		local m = byRecipe[rid]
		if not m then
			m = { recipeID = rid, chars = {}, charSet = {} }
			byRecipe[rid] = m
			list[#list + 1] = m
		end
		if not m.charSet[char] then
			m.charSet[char] = true
			m.chars[#m.chars + 1] = char
		end
		if not list.charSet[char] then
			list.charSet[char] = true
			list.chars[#list.chars + 1] = char
		end
	end
	-- this character's own recipes always count
	for out, rid in pairs(CP.crafts or {}) do Add(rid, me, out) end
	for rid in pairs(DB("learned")[me] or {}) do Add(rid, me) end
	-- other characters' recipes in the ticked professions
	for char, learned in pairs(DB("learned")) do
		if char ~= me then
			for rid in pairs(learned) do
				local c = cache[rid]
				if c and c.o then
					local prof = self:RecipeProf(rid)
					if prof and self:Ticked(prof) then Add(rid, char) end
				end
			end
		end
	end
	for _, list in pairs(makers) do
		table.sort(list.chars, function(a, b)
			if (a == me) ~= (b == me) then return a == me end
			return a < b
		end)
	end
	return makers
end

---------------------------------------------------------------------------
-- The chain
---------------------------------------------------------------------------

local function BasicReagentType()
	return (Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic) or 0
end

-- A recipe's reagent slots ({ qty, items = { itemID, ... } }), what one craft surely makes, its product.
local function Slots(recipeID)
	local read = CP.Calc and CP.Calc.ReadSchematic
	local ok, schematic = Call(read, recipeID)
	if not (ok and type(schematic) == "table") then return nil end
	local basic = BasicReagentType()
	local slots = {}
	for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
		if slot.reagentType == basic and slot.required ~= false then
			local items = {}
			for _, r in ipairs(slot.reagents or {}) do
				if r.itemID then items[#items + 1] = r.itemID end
			end
			if #items > 0 then slots[#slots + 1] = { qty = slot.quantityRequired or 1, items = items } end
		end
	end
	local made = math.max(1, math.floor((schematic.quantityMin or 1) + EPS))
	local out = schematic.outputItemID and schematic.outputItemID > 0 and schematic.outputItemID or nil
	return slots, made, out
end

-- a before b: a complete price first, then the lower one
local function Before(aTotal, aComplete, bTotal, bComplete)
	if aComplete ~= bComplete then return aComplete and true or false end
	if not aTotal then return false end
	if not bTotal then return true end
	return aTotal < bTotal - EPS
end

local Build, BuildCraft

-- One reagent line: `qty` of `itemID`, bought or crafted, whichever is cheaper.
function Build(itemID, qty, stack, depth)
	local n = { itemID = itemID, qty = qty, depth = depth }
	-- the unit price the Craft tab uses (CP:GetReagentCost: the chosen price source, or the vendor price)
	local unit, kind = CP:GetReagentCost(itemID)
	if unit then n.buyTotal, n.buyUnit, n.vendor = unit * qty, unit, kind == "vendor" end
	local list = Chain:Makers()[itemID]
	if list then
		n.who = list.chars
		if stack[itemID] then
			n.loop = true
		elseif depth >= MAX_DEPTH then
			n.deep = true
		else
			stack[itemID] = true
			for _, m in ipairs(list) do
				local opt = BuildCraft(m.recipeID, qty, stack, depth)
				if opt then
					opt.chars = m.chars
					if not n.craft or Before(opt.total, opt.complete, n.craft.total, n.craft.complete) then n.craft = opt end
				end
			end
			stack[itemID] = nil
		end
	end
	local c = n.craft
	n.craftTotal = c and c.total or nil
	if c and c.complete and (not n.buyTotal or c.total < n.buyTotal - EPS) then
		n.best, n.total, n.complete = "craft", c.total, true
	elseif n.buyTotal then
		n.best, n.total, n.complete = "buy", n.buyTotal, true
	elseif c then
		n.best, n.total, n.complete = "craft", c.total, false -- no buy price: crafted, with what is priced
	else
		n.complete = false
	end
	return n
end

-- `qty` items made with a recipe: whole crafts, each slot filled with its cheapest item.
function BuildCraft(recipeID, qty, stack, depth)
	local slots, made, out = Slots(recipeID)
	if not slots or #slots == 0 then return nil end
	local crafts = math.max(1, math.ceil(qty / made - EPS))
	local opt = { recipeID = recipeID, made = made, crafts = crafts, out = out, children = {}, total = 0, complete = true,
		leftover = crafts * made - qty }
	for _, slot in ipairs(slots) do
		local need = slot.qty * crafts
		local best
		for _, alt in ipairs(slot.items) do
			local child = Build(alt, need, stack, depth + 1)
			if not best or Before(child.total, child.complete, best.total, best.complete) then best = child end
		end
		best.alts = #slot.items
		opt.children[#opt.children + 1] = best
		if best.total then opt.total = opt.total + best.total end
		if not best.complete then opt.complete = false end
	end
	return opt
end

-- The whole chain for `wanted` items of a recipe, with its totals. nil when the recipe has no schematic.
function Chain:Compute(recipeID, wanted)
	wanted = math.max(1, math.floor(tonumber(wanted) or 1))
	local _, _, out = Slots(recipeID)
	if not out then
		local eco = CP.Calc and CP.Calc:Get(recipeID)
		out = eco and eco.outputItemID
	end
	local stack = {}
	if out then stack[out] = true end
	local top = BuildCraft(recipeID, wanted, stack, -1)
	if not top then return nil end
	local res = { top = top, recipeID = recipeID, out = out, wanted = wanted, crafts = top.crafts, made = top.made,
		makes = top.crafts * top.made, raw = {}, left = {}, ahCost = 0, vendorCost = 0, crafted = 0, unpriced = 0,
		buyAll = 0, buyAllMissing = 0 }
	local rawByID, leftByID = {}, {}
	local function Walk(n)
		if n.best == "craft" and n.craft then
			res.crafted = res.crafted + 1
			if n.craft.leftover > 0 then
				local l = leftByID[n.itemID]
				if not l then
					l = { itemID = n.itemID, qty = 0 }
					leftByID[n.itemID] = l
					res.left[#res.left + 1] = l
				end
				l.qty = l.qty + n.craft.leftover
			end
			for _, ch in ipairs(n.craft.children) do Walk(ch) end
			return
		end
		local r = rawByID[n.itemID]
		if not r then
			r = { itemID = n.itemID, qty = 0, cost = 0, vendor = n.vendor, priced = true }
			rawByID[n.itemID] = r
			res.raw[#res.raw + 1] = r
		end
		r.qty = r.qty + n.qty
		if n.buyTotal then
			r.cost = r.cost + n.buyTotal
			if n.vendor then res.vendorCost = res.vendorCost + n.buyTotal else res.ahCost = res.ahCost + n.buyTotal end
		else
			r.priced = false
			res.unpriced = res.unpriced + 1
		end
	end
	for _, ch in ipairs(top.children) do
		Walk(ch)
		if ch.buyTotal then res.buyAll = res.buyAll + ch.buyTotal else res.buyAllMissing = res.buyAllMissing + 1 end
	end
	res.cost = res.ahCost + res.vendorCost
	res.complete = res.unpriced == 0
	if res.complete and res.buyAllMissing == 0 then res.saves = res.buyAll - res.cost end
	if out then
		local unit = CP:GetSalePrice(out)
		if unit then
			res.saleUnit = unit
			res.sale = unit * res.makes
			res.cut = res.sale * (CP.settings.ahCut or 0)
			if res.complete then
				res.net = res.sale - res.cut - res.cost
				if res.cost > 0 then res.margin = res.net / res.cost end
			end
		end
		local sell = CP.Vendor and CP.Vendor.GetSellPrice and CP.Vendor:GetSellPrice(out)
		if sell then
			res.vendorUnit = sell
			res.vendorSale = sell * res.makes
			if res.complete then
				res.vendorNet = res.vendorSale - res.cost
				if res.cost > 0 then res.vendorMargin = res.vendorNet / res.cost end
			end
		end
	end
	local function Name(id) return Chain.ItemName(id) or "" end
	table.sort(res.raw, function(a, b)
		if (a.vendor and true or false) ~= (b.vendor and true or false) then return not a.vendor end
		return Name(a.itemID) < Name(b.itemID)
	end)
	table.sort(res.left, function(a, b) return Name(a.itemID) < Name(b.itemID) end)
	return res
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------

local requested = {}
function Chain.ItemName(itemID)
	if not itemID then return nil end
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
	if not name and GetItemInfo then name = GetItemInfo(itemID) end
	if not name and not requested[itemID] and C_Item and C_Item.RequestLoadItemDataByID then
		requested[itemID] = true
		pcall(C_Item.RequestLoadItemDataByID, itemID)
	end
	return name
end

local function ItemIcon(itemID)
	if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(itemID) end
	if GetItemIcon then return GetItemIcon(itemID) end
	return nil
end

local function Money(v)
	return CP:FormatMoney(v, { compact = true, size = 10 })
end

local DASH = "\226\128\148"
local function Gray(text) return CP:Color(C.gray, text) end
local function Body(text) return CP:Color(C.body, text) end
local function Label(text) return CP:Color(C.label, text) end

local function WhoText(chars)
	if not chars or #chars == 0 then return nil end
	local names = {}
	for i, char in ipairs(chars) do
		if i > 3 then names[#names + 1] = "+" .. (#chars - 3) break end
		names[#names + 1] = CharName(char)
	end
	return table.concat(names, ", ")
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local INSET_L, INSET_R = 28, 20  -- the profit panel's insets
local SIDE = 3                   -- the overlay stays inside the recipe details' border
local BOTTOM = 46                -- clears the Track Recipe row
local HEADER_H, ROW_H, INDENT, COL_W = 20, 17, 12, 64
local STAT_H, BAR_H, TAB_H = 15, 26, 20

local function Context()
	local frame = ProfessionsFrame
	local page = frame and frame.CraftingPage
	local form = page and page.SchematicForm
	if not (form and frame:IsShown()) then return nil end
	local info
	if type(form.GetRecipeInfo) == "function" then
		local ok, i = pcall(form.GetRecipeInfo, form)
		if ok then info = i end
	end
	return form, info
end

local function Eligible(info)
	if not (CP.settings and CP.settings.chainTab) then return false end
	if not (info and info.recipeID) then return false end
	if CP.Unlearned and CP.Unlearned.shown then return false end
	return true
end

-- The Craft Chain tab is on screen (the profit panel steps aside then, ProfessionUI.lua).
function Chain:IsShowing()
	if self.tab ~= "chain" then return false end
	local form, info = Context()
	return form ~= nil and Eligible(info)
end

local function SelectTab(b, on)
	b.cpOn = on
	b.Text:SetFontObject(on and "GameFontHighlightSmall" or "GameFontNormalSmall")
	b.Bg:SetColorTexture(on and 0.32 or 0.1, on and 0.25 or 0.08, on and 0.1 or 0.05, on and 0.9 or 0.75)
	b.Line:SetShown(on)
end

local function MakeTab(parent, text, tab)
	local b = CreateFrame("Button", nil, parent)
	b:SetHeight(TAB_H)
	b.Bg = b:CreateTexture(nil, "BACKGROUND")
	b.Bg:SetAllPoints(b)
	b.Line = b:CreateTexture(nil, "ARTWORK")
	b.Line:SetColorTexture(1, 0.82, 0, 0.9)
	b.Line:SetHeight(2)
	b.Line:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 2, 0)
	b.Line:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 0)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	hl:SetColorTexture(1, 0.9, 0.6, 0.1)
	b.Text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	b.Text:SetPoint("CENTER", b, "CENTER", 0, 1)
	b.Text:SetText(text)
	local w = b.Text:GetStringWidth() or 0
	b:SetWidth(math.max(52, math.floor(w + 18)))
	b:SetScript("OnClick", function() Chain:SetTab(tab) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(text)
		GameTooltip:AddLine(tab == "chain"
			and "The whole tree of reagents you can craft, buy or craft for each, the raw materials to buy and the cheapest chain's profit."
			or "The recipe as the game shows it, with CraftProfit's prices and profit panel.", 1, 1, 1, true)
		GameTooltip:AddLine("/cf chain below | inside moves these tabs.", 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	SelectTab(b, false)
	return b
end

local function NewRow(parent)
	local r = CreateFrame("Button", nil, parent)
	r:SetHeight(ROW_H)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(r)
	hl:SetColorTexture(1, 1, 1, 0.06)
	r.Toggle = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	r.Toggle:SetWidth(10)
	r.Icon = r:CreateTexture(nil, "ARTWORK")
	r.Icon:SetSize(14, 14)
	pcall(r.Icon.SetTexCoord, r.Icon, 0.07, 0.93, 0.07, 0.93)
	r.Craft = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.Craft:SetPoint("RIGHT", r, "RIGHT", 0, 0)
	r.Craft:SetWidth(COL_W)
	r.Craft:SetJustifyH("RIGHT")
	r.Buy = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.Buy:SetPoint("RIGHT", r, "RIGHT", -COL_W - 4, 0)
	r.Buy:SetWidth(COL_W)
	r.Buy:SetJustifyH("RIGHT")
	r.Name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.Name:SetJustifyH("LEFT")
	if r.Name.SetWordWrap then r.Name:SetWordWrap(false) end
	for _, fs in ipairs({ r.Buy, r.Craft }) do if fs.SetWordWrap then fs:SetWordWrap(false) end end
	r:SetScript("OnClick", function(self)
		if self.cpLine and self.cpLine.canOpen then Chain:Toggle(self.cpLine) end
	end)
	r:SetScript("OnEnter", function(self) Chain:RowTooltip(self) end)
	r:SetScript("OnLeave", GameTooltip_Hide)
	return r
end

local function NewStat(parent)
	local s = CreateFrame("Frame", nil, parent)
	s:SetHeight(STAT_H)
	s.L = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	s.L:SetPoint("LEFT", s, "LEFT", 0, 0)
	s.L:SetJustifyH("LEFT")
	s.R = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	s.R:SetPoint("RIGHT", s, "RIGHT", 0, 0)
	s.R:SetJustifyH("RIGHT")
	s:SetScript("OnEnter", function(self)
		if not self.cpTip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		for i, line in ipairs(self.cpTip) do
			if i == 1 then GameTooltip:AddLine(line) else GameTooltip:AddLine(line, 1, 1, 1, true) end
		end
		GameTooltip:Show()
	end)
	s:SetScript("OnLeave", GameTooltip_Hide)
	return s
end

-- The recipe details' own background (read from the form, nothing written to it), cropped to the part the page
-- covers so it lines up with the art around it (PaintBackground). A plain dark one when the form shows none.
local function DressBackground(f, form)
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(f)
	for _, src in ipairs({ form.Background, form.MinimalBackground }) do
		if not f.cpBgSrc and src and type(src.IsShown) == "function" and src:IsShown() then
			local okA, atlas = Call(src.GetAtlas, src)
			local dressed = false
			if okA and atlas then
				dressed = Call(bg.SetAtlas, bg, atlas)
			else
				local okT, file = Call(src.GetTexture, src)
				if okT and file then dressed = Call(bg.SetTexture, bg, file) end
			end
			if dressed then
				-- the source's own texture coordinates: those of its atlas, or those it was given
				local okC, ulx, uly, _, _, _, _, lrx, lry = Call(src.GetTexCoord, src)
				if okC and ulx then
					f.cpBgSrc, f.cpCoords = src, { ulx, lrx, uly, lry }
				else
					f.cpBgSrc, f.cpCoords = src, { 0, 1, 0, 1 }
				end
			end
		end
	end
	if not f.cpBgSrc then bg:SetColorTexture(0.07, 0.06, 0.05, 1) end
	return bg
end

-- The page's share of the source art: its rectangle inside the source's, as texture coordinates.
local function PaintBackground(f)
	local src, bg, c = f.cpBgSrc, f.Bg, f.cpCoords
	if not (src and bg and c) then return end
	local sl, sr, st, sb = src:GetLeft(), src:GetRight(), src:GetTop(), src:GetBottom()
	local fl, fr, ft, fb = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
	if not (sl and sr and st and sb and fl and fr and ft and fb) or sr - sl < 1 or st - sb < 1 then return end
	local function Clamp(x) return math.max(0, math.min(1, x)) end
	local L, R, T, B = c[1], c[2], c[3], c[4]
	local u0 = L + (R - L) * Clamp((fl - sl) / (sr - sl))
	local u1 = L + (R - L) * Clamp((fr - sl) / (sr - sl))
	local v0 = T + (B - T) * Clamp((st - ft) / (st - sb))
	local v1 = T + (B - T) * Clamp((st - fb) / (st - sb))
	pcall(bg.SetTexCoord, bg, u0, u1, v0, v1)
end

local function ScrollFrame(parent)
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, parent, "ScrollFrameTemplate")
	if ok and scroll and scroll.ScrollBar then return scroll end
	if ok and scroll then scroll:Hide() end
	return CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
end

function Chain:EnsureFrames(form)
	if self.form == form and self.overlay then return true end
	if self.overlay then return false end -- built for another form
	self.form = form

	-- the tabs
	local tabs = CP:HideFromGamepad(CreateFrame("Frame", "CraftProfitChainTabs", form))
	tabs:SetFrameLevel(form:GetFrameLevel() + 45)
	tabs:SetHeight(TAB_H)
	tabs.Craft = MakeTab(tabs, "Craft", "craft")
	tabs.Chain = MakeTab(tabs, "Craft Chain", "chain")
	tabs.Craft:SetPoint("LEFT", tabs, "LEFT", 0, 0)
	tabs.Chain:SetPoint("LEFT", tabs.Craft, "RIGHT", 2, 0)
	tabs:SetWidth(tabs.Craft:GetWidth() + tabs.Chain:GetWidth() + 2)
	tabs:Hide()
	self.tabs = tabs

	-- "Shopping List" left of the tabs: shows the shopping list next to the profession window (Shopping.lua)
	local shop = CP:HideFromGamepad(CreateFrame("Button", "CraftProfitShoppingListButton", form, "UIPanelButtonTemplate"))
	shop:SetFrameLevel(form:GetFrameLevel() + 45)
	shop:SetHeight(TAB_H)
	shop:SetText("Shopping List")
	do
		local fs = shop:GetFontString()
		local w = fs and fs:GetStringWidth()
		shop:SetWidth((w and w > 0) and (math.ceil(w) + 20) or 96)
	end
	shop:SetScript("OnClick", function() if CP.Shopping then CP.Shopping:ToggleProfWindow() end end)
	shop:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Shopping list")
		local n = CP.Shopping and #CP.Shopping:Recipes() or 0
		GameTooltip:AddLine(string.format("%d recipe%s on the list. Click to show or hide the list next to the profession window. Buy the reagents at the Auction House.",
			n, n == 1 and "" or "s"), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	shop:SetScript("OnLeave", GameTooltip_Hide)
	shop:Hide()
	self.shopButton = shop

	-- the page: from "Reagents:" down to the Track Recipe row
	local f = CP:HideFromGamepad(CreateFrame("Frame", "CraftProfitChainPage", form))
	f:SetFrameLevel(form:GetFrameLevel() + 40)
	f:EnableMouse(true) -- the reagent slots and panels underneath take no clicks
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f.Bg = DressBackground(f, form)
	f:SetScript("OnSizeChanged", function(self) PaintBackground(self) end)
	f:Hide()
	self.overlay = f

	f.Title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.Title:SetPoint("TOPLEFT", f, "TOPLEFT", INSET_L - SIDE, -4)
	f.Title:SetText("Reagents:")
	f.CraftHead = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.CraftHead:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(INSET_R - SIDE) - 24, -6)
	f.CraftHead:SetWidth(COL_W)
	f.CraftHead:SetJustifyH("RIGHT")
	f.CraftHead:SetText("Craft")
	f.BuyHead = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.BuyHead:SetPoint("RIGHT", f.CraftHead, "LEFT", -4, 0)
	f.BuyHead:SetWidth(COL_W)
	f.BuyHead:SetJustifyH("RIGHT")
	f.BuyHead:SetText("Buy")

	local scroll = ScrollFrame(f)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", INSET_L - SIDE, -HEADER_H - 2)
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(INSET_R - SIDE) - 24, BAR_H + 4)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(260, 100)
	Call(scroll.SetScrollChild, scroll, content)
	scroll:SetScript("OnSizeChanged", function(self, w) content:SetWidth(math.max(120, w or self:GetWidth() or 260)) end)
	f.Scroll, f.Content = scroll, content
	f.Rows, f.Stats, f.Heads, f.Lines = {}, {}, {}, {}

	-- the bar: how many to make, what that makes
	local bar = CreateFrame("Frame", nil, f)
	bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", INSET_L - SIDE, 2)
	bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(INSET_R - SIDE), 2)
	bar:SetHeight(BAR_H)
	f.Bar = bar
	bar.Label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.Label:SetPoint("LEFT", bar, "LEFT", 0, 0)
	bar.Label:SetText(Label("Make"))
	local box = CreateFrame("EditBox", nil, bar, "InputBoxTemplate")
	box:SetSize(38, 18)
	box:SetPoint("LEFT", bar.Label, "RIGHT", 10, 0)
	box:SetAutoFocus(false)
	Call(box.SetNumeric, box, true)
	Call(box.SetMaxLetters, box, 4)
	Call(box.SetJustifyH, box, "CENTER")
	box:SetText("1")
	box:SetScript("OnTextChanged", function(self, userInput)
		if not userInput then return end
		local n = tonumber(self:GetText())
		if n and n >= 1 then Chain:SetWanted(n, true) end
	end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEditFocusLost", function(self) self:SetText(tostring(Chain.wanted)) end)
	box:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("How many to make")
		GameTooltip:AddLine("The number of items wanted. Every number on this tab follows it. Each level is rounded up to whole crafts; what that makes beyond the need is listed as left over.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	box:SetScript("OnLeave", GameTooltip_Hide)
	bar.Box = box
	-- sits beside the "Raw materials to buy:" heading; Render places it
	local add = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	add:SetSize(96, 20)
	add:Hide()
	add:SetText("Add to S-List")
	do -- fit the label
		local fs = add:GetFontString()
		local w = fs and fs:GetStringWidth()
		if w and w > 0 then add:SetWidth(math.ceil(w) + 24) end
	end
	add:SetScript("OnClick", function() Chain:AddToShopping() end)
	add:SetScript("OnEnter", function(self)
		local res = Chain.result
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Add to shopping list")
		GameTooltip:AddLine(string.format("Adds %d craft%s of this recipe, like Add to S-List on the Craft tab, but lists the cheapest chain's raw materials under it instead of the recipe's own reagents.",
			res and res.crafts or 1, (res and res.crafts or 1) == 1 and "" or "s"), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	add:SetScript("OnLeave", GameTooltip_Hide)
	bar.Add = add
	bar.Note = bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	bar.Note:SetPoint("LEFT", box, "RIGHT", 10, 0)
	bar.Note:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
	bar.Note:SetJustifyH("LEFT")
	if bar.Note.SetWordWrap then bar.Note:SetWordWrap(false) end
	return true
end

-- The page covers the recipe details from "Reagents:" down; without a Reagents block, from where it would be.
local function PlaceOverlay(f, form)
	f:ClearAllPoints()
	local reagents = form.Reagents
	local top = reagents and type(reagents.GetTop) == "function" and reagents:GetTop()
	if top then
		f:SetPoint("TOP", reagents, "TOP", 0, 4)
		f:SetPoint("LEFT", form, "LEFT", SIDE, 0)
		f:SetPoint("RIGHT", form, "RIGHT", -SIDE, 0)
		f:SetPoint("BOTTOM", form, "BOTTOM", 0, BOTTOM)
	else
		f:SetPoint("TOPLEFT", form, "TOPLEFT", SIDE, -130)
		f:SetPoint("BOTTOMRIGHT", form, "BOTTOMRIGHT", -SIDE, BOTTOM)
	end
end

local function TrackBox(form)
	local cb = form.TrackRecipeCheckbox or form.TrackRecipeCheckBox
	if cb and type(cb.IsShown) == "function" and cb:IsShown() then return cb end
	return nil
end

function Chain:PlaceTabs()
	local tabs, form = self.tabs, self.form
	if not (tabs and form) then return end
	tabs:ClearAllPoints()
	if CP.settings.chainTabs == "inside" then
		tabs:SetPoint("TOPRIGHT", form, "TOPRIGHT", -10, -8)
		return
	end
	local track = TrackBox(form)
	if track then
		tabs:SetPoint("RIGHT", track, "LEFT", -6, 0)
		-- no room left of Track Recipe: the corner itself
		local left, formLeft = tabs:GetLeft(), form:GetLeft()
		if left and formLeft and left < formLeft + 4 then
			tabs:ClearAllPoints()
			tabs:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 8, 12)
		end
	else
		tabs:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 8, 12)
	end
end

-- Shopping List sits left of the Craft tab; without the tabs (or with them inside the page), left of Track
-- Recipe, or in the corner.
function Chain:PlaceShopButton()
	local b, tabs, form = self.shopButton, self.tabs, self.form
	if not (b and form) then return end
	b:ClearAllPoints()
	local track = TrackBox(form)
	if tabs and tabs:IsShown() and CP.settings.chainTabs ~= "inside" then
		b:SetPoint("RIGHT", tabs, "LEFT", -6, 0)
		-- no room left of the tabs (they sit in the corner): right of them instead
		local left, formLeft = b:GetLeft(), form:GetLeft()
		if left and formLeft and left < formLeft + 4 then
			b:ClearAllPoints()
			b:SetPoint("LEFT", tabs, "RIGHT", 6, 0)
		end
	elseif track then
		b:SetPoint("RIGHT", track, "LEFT", -6, 0)
	else
		b:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 8, 12)
	end
	b:Show()
end

function Chain:Update()
	local form, info = Context()
	if not form then
		if self.overlay then self.overlay:Hide() end
		if self.tabs then self.tabs:Hide() end
		if self.shopButton then self.shopButton:Hide() end
		return
	end
	if not self:EnsureFrames(form) then return end
	if not Eligible(info) then
		self.tabs:Hide()
		self.overlay:Hide()
		self:PlaceShopButton()
		return
	end
	self.tabs:Show()
	self:PlaceTabs()
	self:PlaceShopButton()
	SelectTab(self.tabs.Craft, self.tab ~= "chain")
	SelectTab(self.tabs.Chain, self.tab == "chain")
	if self.tab == "chain" then
		PlaceOverlay(self.overlay, form)
		self.overlay:Show()
		PaintBackground(self.overlay)
		self:Render(info)
	else
		self.overlay:Hide()
	end
	-- the corner check reads positions: once more after this frame's layout
	if not self.placeSoon and C_Timer and C_Timer.After then
		self.placeSoon = true
		C_Timer.After(0, function()
			self.placeSoon = false
			if self.tabs and self.tabs:IsShown() then self:PlaceTabs() end
			self:PlaceShopButton()
			if self.overlay and self.overlay:IsShown() then PaintBackground(self.overlay) end
		end)
	end
end

function Chain:SetTab(tab)
	if tab ~= "chain" then tab = "craft" end
	local changed = self.tab ~= tab
	self.tab = tab
	self:Update()
	if not changed then return end
	local form, info = Context()
	if form and CP.UI then
		CP.UI:UpdateDetail(form, info) -- the profit panel shows again on Craft, steps aside on Craft Chain
		if info and tab == "craft" then CP.UI:DecorateSlots(form) end
	end
end

function Chain:SetWanted(n, fromBox)
	n = math.max(1, math.min(9999, math.floor(tonumber(n) or 1)))
	if n == self.wanted then return end
	self.wanted = n
	if not fromBox and self.overlay then self.overlay.Bar.Box:SetText(tostring(n)) end
	self:RefreshSoon()
end

function Chain:Toggle(line)
	self.expanded[line.key] = not line.open
	self:Render()
end

function Chain:RefreshSoon()
	if self.pending then return end
	if not (self.overlay and self.overlay:IsShown()) and not (self.tabs and self.tabs:IsShown()) then return end
	self.pending = true
	local function Run()
		self.pending = false
		self:Update()
	end
	if C_Timer and C_Timer.After then C_Timer.After(0.05, Run) else Run() end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function Flatten(nodes, depth, parentKey, out)
	for i, n in ipairs(nodes) do
		local key = parentKey .. "/" .. i .. ":" .. n.itemID
		local canOpen = n.craft ~= nil and #n.craft.children > 0
		local open = false
		if canOpen then
			local choice = Chain.expanded[key]
			if choice == nil then open = n.best == "craft" else open = choice end
		end
		out[#out + 1] = { node = n, depth = depth, key = key, canOpen = canOpen, open = open }
		if open then Flatten(n.craft.children, depth + 1, key, out) end
	end
	return out
end

local function BuyText(n, cheaper)
	if not n.buyTotal then return Gray("no price") end
	local text = Money(n.buyTotal)
	return cheaper and CP:Color(C.profit, text) or Body(text)
end

local function CraftText(n, cheaper)
	if n.loop then return Gray("loop") end
	if n.deep then return Gray("too deep") end
	if not n.craft then return Gray(DASH) end
	local text = Money(n.craft.total) .. (n.craft.complete and "" or "+")
	return cheaper and CP:Color(C.profit, text) or Body(text)
end

function Chain:Render(info)
	local f = self.overlay
	if not (f and f:IsShown()) then return end
	if not info then
		local _, i = Context()
		info = i
	end
	if not (info and info.recipeID) then return end
	if info.recipeID ~= self.recipeID then
		self.recipeID = info.recipeID
		self.wanted = 1
		wipe(self.expanded)
	end
	if not f.Bar.Box:HasFocus() then f.Bar.Box:SetText(tostring(self.wanted)) end

	local ok, res = pcall(self.Compute, self, info.recipeID, self.wanted)
	if not ok then
		CP:Debug("craft chain failed: %s", tostring(res))
		res = nil
	end
	self.result = res
	self.recipeName = info.name
	local content = f.Content
	local width = content:GetWidth() or 260
	local y = 0
	local nRow, nStat, nHead, nLine = 0, 0, 0, 0
	local function Row()
		nRow = nRow + 1
		local r = f.Rows[nRow] or NewRow(content)
		f.Rows[nRow] = r
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		r:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
		r:Show()
		y = y - ROW_H
		return r
	end
	local function Head(text, gap)
		y = y - (gap or 8)
		nHead = nHead + 1
		local h = f.Heads[nHead]
		if not h then
			h = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			h:SetJustifyH("LEFT")
			f.Heads[nHead] = h
		end
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		h:SetText(text)
		h:Show()
		y = y - 16
	end
	local function Stat(label, value, tip, big)
		nStat = nStat + 1
		local s = f.Stats[nStat] or NewStat(content)
		f.Stats[nStat] = s
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		s:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
		s.L:SetFontObject(big and "GameFontHighlight" or "GameFontHighlightSmall")
		s.R:SetFontObject(big and "GameFontHighlightMedium" or "GameFontHighlightSmall")
		s:SetHeight(big and 20 or STAT_H)
		s.L:SetText(Label(label))
		s.R:SetText(value)
		s.cpTip = tip
		s:EnableMouse(tip ~= nil)
		s:Show()
		y = y - (big and 20 or STAT_H)
	end
	local function Divider()
		y = y - 3
		nLine = nLine + 1
		local t = f.Lines[nLine]
		if not t then
			t = content:CreateTexture(nil, "ARTWORK")
			t:SetColorTexture(0.23, 0.18, 0.12, 1)
			t:SetHeight(1)
			f.Lines[nLine] = t
		end
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		t:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
		t:Show()
		y = y - 4
	end

	if not res then
		local r = Row()
		r.cpLine = nil
		r.Toggle:SetText("")
		r.Icon:Hide()
		r.Name:ClearAllPoints()
		r.Name:SetPoint("LEFT", r, "LEFT", 0, 0)
		r.Name:SetPoint("RIGHT", r, "RIGHT", 0, 0)
		r.Name:SetText(Gray("No reagents known for this recipe yet."))
		r.Buy:SetText("")
		r.Craft:SetText("")
		f.Bar.Note:SetText("")
		f.Bar.Add:Hide()
	else
		-- the tree
		for _, line in ipairs(Flatten(res.top.children, 0, "", {})) do
			local n = line.node
			local r = Row()
			r.cpLine = line
			local x = line.depth * INDENT
			r.Toggle:ClearAllPoints()
			r.Toggle:SetPoint("LEFT", r, "LEFT", x, 0)
			r.Toggle:SetText(line.canOpen and (line.open and "-" or "+") or "")
			r.Icon:ClearAllPoints()
			r.Icon:SetPoint("LEFT", r, "LEFT", x + 11, 0)
			r.Icon:SetTexture(ItemIcon(n.itemID))
			r.Icon:Show()
			r.Name:ClearAllPoints()
			r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 4, 0)
			r.Name:SetPoint("RIGHT", r.Buy, "LEFT", -4, 0)
			local name = Chain.ItemName(n.itemID) or ("item " .. n.itemID)
			local who = n.craft and WhoText(n.craft.chars or n.who) or WhoText(n.who)
			r.Name:SetText(Body(n.qty .. "x ") .. name .. (n.vendor and Gray(" (V)") or "") .. (who and Gray("  " .. who) or ""))
			local craftWins = n.buyTotal and n.craft and n.craft.complete and n.best == "craft"
			-- green marks the route taken: buying, including raw materials that have no craft at all
			r.Buy:SetText(BuyText(n, n.best == "buy"))
			r.Craft:SetText(CraftText(n, craftWins))
		end

		-- raw materials
		Head("Raw materials to buy:", 10)
		local add = f.Bar.Add
		add:ClearAllPoints()
		add:SetPoint("LEFT", f.Heads[nHead], "RIGHT", 8, 0)
		add:Show()
		if #res.raw == 0 then
			local r = Row()
			r.cpLine = nil
			r.Toggle:SetText("")
			r.Icon:Hide()
			r.Name:ClearAllPoints()
			r.Name:SetPoint("LEFT", r, "LEFT", 0, 0)
			r.Name:SetPoint("RIGHT", r.Buy, "LEFT", -4, 0)
			r.Name:SetText(Gray("nothing"))
			r.Buy:SetText("")
			r.Craft:SetText("")
		end
		for _, m in ipairs(res.raw) do
			local r = Row()
			r.cpLine = { raw = m }
			r.Toggle:SetText("")
			r.Icon:ClearAllPoints()
			r.Icon:SetPoint("LEFT", r, "LEFT", 0, 0)
			r.Icon:SetTexture(ItemIcon(m.itemID))
			r.Icon:Show()
			r.Name:ClearAllPoints()
			r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 4, 0)
			r.Name:SetPoint("RIGHT", r.Buy, "LEFT", -4, 0)
			r.Name:SetText(Body(m.qty .. "x ") .. (Chain.ItemName(m.itemID) or ("item " .. m.itemID)) .. (m.vendor and Gray(" (V)") or ""))
			r.Buy:SetText("")
			r.Craft:SetText(m.priced and Body(Money(m.cost)) or Gray("no price"))
		end
		if #res.left > 0 then
			Head("Left over:", 8)
			for _, l in ipairs(res.left) do
				local r = Row()
				r.cpLine = { left = l }
				r.Toggle:SetText("")
				r.Icon:ClearAllPoints()
				r.Icon:SetPoint("LEFT", r, "LEFT", 0, 0)
				r.Icon:SetTexture(ItemIcon(l.itemID))
				r.Icon:Show()
				r.Name:ClearAllPoints()
				r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 4, 0)
				r.Name:SetPoint("RIGHT", r.Buy, "LEFT", -4, 0)
				r.Name:SetText(Body(l.qty .. "x ") .. (Chain.ItemName(l.itemID) or ("item " .. l.itemID)))
				r.Buy:SetText("")
				r.Craft:SetText("")
			end
		end

		-- totals, laid out like the profit panel
		Head("Profit (Cheapest chain):", 12)
		local unpriced = res.unpriced > 0 and Gray(string.format(" +%d unpriced", res.unpriced)) or ""
		Stat("Auction House cost", Body(Money(res.ahCost)) .. unpriced)
		Stat("Vendor cost (V)", Body(Money(res.vendorCost)))
		Stat(string.format("Cheapest chain cost (%d crafted)", res.crafted), Body(Money(res.cost)) .. unpriced)
		Stat("Buy every reagent", res.buyAllMissing == 0 and Body(Money(res.buyAll))
			or (Body(Money(res.buyAll)) .. Gray(string.format(" +%d unpriced", res.buyAllMissing))))
		local saves = res.saves
		Stat("Crafting saves", saves and CP:Color(saves > 0 and C.profit or C.body, Money(saves)) or Gray(DASH))
		Divider()
		local vendorLead = CP.settings.netBasis == "vendor"
		local net, margin = res.net, res.margin
		if vendorLead then net, margin = res.vendorNet, res.vendorMargin end
		local netText
		if net then
			local pct = CP:FormatMargin(margin)
			netText = CP:Color(net >= 0 and C.profit or C.loss, CP:FormatMoney(net, { sign = true }) .. (pct and ("  (" .. pct .. ")") or ""))
		elseif not res.out then
			netText = Gray("no sellable output")
		elseif vendorLead and not res.vendorUnit then
			netText = Gray("no vendor price")
		else
			netText = Gray(DASH)
		end
		local tip = { vendorLead and "Vendor net" or "Net profit" }
		if vendorLead then
			tip[#tip + 1] = res.vendorUnit and string.format("Vendor sell price %s x %d = %s, no cut.", CP:FormatMoney(res.vendorUnit), res.makes,
				CP:FormatMoney(res.vendorSale)) or "Vendors do not buy this item (or its price is not known yet)."
		else
			tip[#tip + 1] = res.saleUnit and string.format("Sale price %s x %d = %s, minus the AH cut (%d%%) %s.", CP:FormatMoney(res.saleUnit), res.makes,
				CP:FormatMoney(res.sale), math.floor((CP.settings.ahCut or 0) * 100 + 0.5), CP:FormatMoney(res.cut or 0)) or "No sale price for this item yet."
		end
		tip[#tip + 1] = "Minus the cheapest chain's cost " .. CP:FormatMoney(res.cost) .. "."
		Stat(vendorLead and "Vendor net" or "Net profit", netText, tip, true)

		f.Bar.Note:SetText(string.format("%d craft%s, makes %d", res.crafts, res.crafts == 1 and "" or "s", res.makes))
	end

	for i = nRow + 1, #f.Rows do f.Rows[i]:Hide() f.Rows[i].cpLine = nil end
	for i = nStat + 1, #f.Stats do f.Stats[i]:Hide() end
	for i = nHead + 1, #f.Heads do f.Heads[i]:Hide() end
	for i = nLine + 1, #f.Lines do f.Lines[i]:Hide() end
	content:SetHeight(math.max(10, -y + 6))
	if width < 120 then content:SetWidth(math.max(120, f.Scroll:GetWidth() or 260)) end
	f.Bar.Add:SetEnabled(res ~= nil and #res.raw > 0)
end

function Chain:RowTooltip(row)
	local line = row.cpLine
	if not line then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if line.raw then
		local m = line.raw
		GameTooltip:AddLine(Chain.ItemName(m.itemID) or ("item " .. m.itemID))
		GameTooltip:AddDoubleLine("To buy", tostring(m.qty), 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:AddDoubleLine(m.vendor and "From a vendor" or "Auction House", m.priced and CP:FormatMoney(m.cost) or "no price", 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:Show()
		return
	end
	if line.left then
		GameTooltip:AddLine(Chain.ItemName(line.left.itemID) or ("item " .. line.left.itemID))
		GameTooltip:AddLine(string.format("%d made beyond what the chain needs: whole crafts make more than the need.", line.left.qty), 1, 1, 1, true)
		GameTooltip:Show()
		return
	end
	local n = line.node
	GameTooltip:AddLine(Chain.ItemName(n.itemID) or ("item " .. n.itemID))
	GameTooltip:AddDoubleLine("Needed", tostring(n.qty), 0.8, 0.8, 0.8, 1, 1, 1)
	if n.buyTotal then
		GameTooltip:AddDoubleLine(n.vendor and "Buy (vendor)" or "Buy (Auction House)",
			CP:FormatMoney(n.buyTotal) .. (n.qty > 1 and ("  (" .. CP:FormatMoney(n.buyUnit) .. " ea)") or ""), 0.8, 0.8, 0.8, 1, 1, 1)
	else
		GameTooltip:AddDoubleLine("Buy", "no price", 0.8, 0.8, 0.8, 0.6, 0.6, 0.6)
	end
	local c = n.craft
	if c then
		GameTooltip:AddDoubleLine("Craft", CP:FormatMoney(c.total) .. (c.complete and "" or " + unpriced"), 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:AddDoubleLine("Crafts", string.format("%d (makes %d%s)", c.crafts, c.crafts * c.made,
			c.leftover > 0 and string.format(", %d left over", c.leftover) or ""), 0.8, 0.8, 0.8, 1, 1, 1)
	elseif n.loop then
		GameTooltip:AddLine("Recipe loop: making it needs this item itself further down, so it is not crafted here.", 1, 0.5, 0.3, true)
	elseif n.deep then
		GameTooltip:AddLine("The chain goes too deep here: not crafted further.", 0.6, 0.6, 0.6, true)
	end
	local who = c and c.chars or n.who
	if who and #who > 0 then
		local me = CP:GetCharKey()
		local names = {}
		for _, char in ipairs(who) do names[#names + 1] = CharName(char) .. (char == me and " (you)" or "") end
		GameTooltip:AddLine("Can make it: " .. table.concat(names, ", "), 1, 0.82, 0, true)
	end
	if n.alts and n.alts > 1 then
		GameTooltip:AddLine(string.format("This slot takes any of %d items: the cheapest is used.", n.alts), 0.6, 0.6, 0.6, true)
	end
	if n.buyTotal and c and c.complete then
		local diff = n.buyTotal - c.total
		if diff > EPS then
			GameTooltip:AddLine("Crafting is cheaper by " .. CP:FormatMoney(diff) .. ".", 0.3, 0.82, 0.22, true)
		elseif diff < -EPS then
			GameTooltip:AddLine("Buying is cheaper by " .. CP:FormatMoney(-diff) .. ".", 0.3, 0.82, 0.22, true)
		else
			GameTooltip:AddLine("Buying and crafting cost the same.", 1, 1, 1, true)
		end
	elseif c and not n.buyTotal then
		GameTooltip:AddLine("No buy price: crafted.", 0.6, 0.6, 0.6, true)
	end
	if line.canOpen then
		GameTooltip:AddLine(line.open and "Click to close." or "Click to open.", 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

function Chain:AddToShopping()
	local res = self.result
	local shop = CP.Shopping
	if not (res and shop and shop.AddChain) then return end
	local raw = {}
	for _, m in ipairs(res.raw) do raw[#raw + 1] = { itemID = m.itemID, qty = m.qty, vendor = m.vendor } end
	local name = self.recipeName or ("Recipe " .. res.recipeID)
	local total = shop:AddChain(res.recipeID, res.crafts, name, raw)
	CP:Print("Shopping list: %s x%d (chain)%s, %d raw material%s. Open the Auction House to buy them.", name, total,
		total > res.crafts and string.format(" (+%d)", res.crafts) or "", #raw, #raw == 1 and "" or "s")
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

CP:On("FORM_INIT", function(_, info)
	if info and info.recipeID ~= Chain.recipeID and Chain.recipeID ~= nil then
		Chain.recipeID = info.recipeID
		Chain.wanted = 1
		wipe(Chain.expanded)
		if Chain.overlay then Chain.overlay.Bar.Box:SetText("1") end
	elseif info and Chain.recipeID == nil then
		Chain.recipeID = info.recipeID
	end
	Chain:Update()
end)

-- the window always opens on Craft
local function Reset()
	Chain.tab = "craft"
	Chain.wanted = 1
	Chain.recipeID = nil
	wipe(Chain.expanded)
	if Chain.overlay then Chain.overlay:Hide() Chain.overlay.Bar.Box:SetText("1") end
end
CP:RegisterEvent("TRADE_SKILL_SHOW", function()
	Reset()
	Chain:RecordSoon()
end)
CP:RegisterEvent("TRADE_SKILL_CLOSE", Reset)
CP:RegisterEvent("TRADE_SKILL_LIST_UPDATE", function() Chain:RecordSoon() end)

function Chain:RecordSoon()
	if self.recordPending then return end
	self.recordPending = true
	local function Run()
		self.recordPending = false
		local ok, err = pcall(self.RecordOpenProfession, self)
		if not ok then CP:Debug("craft chain: profession not recorded: %s", tostring(err)) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(0.5, Run) else Run() end
end

local function OwnSoon(delay)
	local function Run()
		local ok, err = pcall(Chain.RecordOwnProfessions, Chain)
		if not ok then CP:Debug("craft chain: professions not read: %s", tostring(err)) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(delay or 0, Run) else Run() end
end
CP:RegisterEvent("PLAYER_LOGIN", function() OwnSoon(3) end)
CP:RegisterEvent("SKILL_LINES_CHANGED", function()
	if Chain.skillPending then return end
	Chain.skillPending = true
	if C_Timer and C_Timer.After then
		C_Timer.After(2, function() Chain.skillPending = false OwnSoon(0) end)
	else
		Chain.skillPending = false
		OwnSoon(0)
	end
end)

local function Changed()
	Chain:Invalidate()
	Chain:RefreshSoon()
end
CP:On("CRAFTS_UPDATED", Changed)
CP:On("PROFESSIONS_UPDATED", Changed)
CP:On("DB_ADOPTED", function()
	wipe(unknownProf)
	Changed()
	OwnSoon(0) -- the loaded settings may not have this character's professions ticked yet
end)
CP:On("SETTINGS_CHANGED", function(key)
	if key == nil or key == "chainProfs" then Chain:Invalidate() end
	if key == "chainTab" and not CP.settings.chainTab and Chain.tab == "chain" then
		Chain:SetTab("craft")
		return
	end
	if key == "chainTab" or key == "chainTabs" then
		Chain:Update()
		return
	end
	Chain:RefreshSoon()
end)
CP:On("PRICES_UPDATED", function() Chain:RefreshSoon() end)
CP:On("VENDOR_UPDATED", function() Chain:RefreshSoon() end)
CP:RegisterEvent("GET_ITEM_INFO_RECEIVED", function()
	if Chain.overlay and Chain.overlay:IsShown() then Chain:RefreshSoon() end
end)

-- CraftProfit's unlearned recipe page covers the recipe details: no tabs over it
if CP.Unlearned and hooksecurefunc then
	if type(CP.Unlearned.ShowPanel) == "function" then hooksecurefunc(CP.Unlearned, "ShowPanel", function() Chain:Update() end) end
	if type(CP.Unlearned.HidePanel) == "function" then hooksecurefunc(CP.Unlearned, "HidePanel", function() Chain:Update() end) end
end
