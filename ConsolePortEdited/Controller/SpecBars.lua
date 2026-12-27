---------------------------------------------------------------
-- Action bars of both specs
---------------------------------------------------------------
-- The game shows only the bars of the active spec. This remembers
-- what each spec has on its bars, gamepad slots included, and can
-- put the bars of the first spec on the second one:
--  * a skill the second spec does not know is left out,
--  * a place that is empty in the first spec is not touched.
-- Nothing is placed without a yes, and the copy can be undone.

local _, db = ...; local L = db.Locale;
if not CPAPI.IsCamelotVersion then return end;

local MAIN_SPEC     = 1;
local SETTLE_TIME   = 1.5; -- the bars arrive a moment after the spec
local MIN_WIPED     = 10;  -- a full bar set that suddenly halves is kept
local ANY_MOUNT     = 268435455;
local SLOT_RANGES   = { {1, 120}, {145, 180}, {181, 360} }; -- without vehicle and override pages

local GetActionText    = C_ActionBar and C_ActionBar.GetActionText or GetActionText;
local GetActionTexture = C_ActionBar and C_ActionBar.GetActionTexture or GetActionTexture;
local IsSpellKnown     = C_SpellBook and C_SpellBook.IsSpellKnown or IsPlayerSpell;

local PICKUP = {
	spell = function(id) C_Spell.PickupSpell(id) end;
	item  = function(id) C_Item.PickupItem(id) end;
	macro = function(_, name)
		local index = name and GetMacroIndexByName(name);
		if index and index > 0 then PickupMacro(index) end;
	end;
	summonmount = function(id)
		if ( id == ANY_MOUNT ) then return C_MountJournal.Pickup(0) end;
		local spellID = select(2, C_MountJournal.GetMountInfoByID(id))
		if spellID then C_Spell.PickupSpell(spellID) end;
	end;
	summonpet = function(id) C_PetJournal.PickupPet(id) end;
	equipmentset = function(id)
		local setID = tonumber(id) or C_EquipmentSet.GetEquipmentSetID(id)
		if setID then C_EquipmentSet.PickupEquipmentSet(setID) end;
	end;
};

---------------------------------------------------------------
local SpecBars = CreateFrame('Frame', '$parentSpecBars', ConsolePort)
---------------------------------------------------------------
db:Register('SpecBars', SpecBars)

local function Readable(value)
	if not CPAPI.IsSecret(value) then return value end;
end

local function GetActiveSpec()
	return Readable(C_SpecializationInfo.GetActiveSpecGroup())
end

local function ForEachSlot(callback)
	for _, range in ipairs(SLOT_RANGES) do
		for slot = range[1], range[2] do callback(slot) end;
	end
end

-- @return entry : { kind, id, icon, name }, nil if empty, false if unreadable
local function ReadSlot(slot)
	local kind, id = GetActionInfo(slot)
	if ( kind == nil ) then return nil end;
	kind, id = Readable(kind), Readable(id);
	if not kind or not id then return false end;
	return { kind = kind, id = id, icon = Readable(GetActionTexture(slot)), name = Readable(GetActionText(slot)) };
end

local function IsSame(a, b)
	if not a or not b or a.kind ~= b.kind then return false end;
	if ( a.kind == 'macro' ) then return a.name == b.name end; -- the index moves
	return a.id == b.id;
end

local function Place(slot, entry)
	local pickup = PICKUP[entry.kind];
	if not pickup then return false end;
	ClearCursor()
	pcall(pickup, entry.id, entry.name)
	local placed = GetCursorInfo() ~= nil;
	if placed then PlaceAction(slot) end;
	ClearCursor()
	return placed;
end

local function Count(slots)
	local count = 0;
	for _ in pairs(slots) do count = count + 1 end;
	return count;
end

---------------------------------------------------------------
-- Remembering
---------------------------------------------------------------
function SpecBars:Read()
	local slots, readable = {}, true;
	ForEachSlot(function(slot)
		local entry = ReadSlot(slot)
		if ( entry == false ) then readable = false end;
		slots[slot] = entry or nil;
	end)
	return readable and slots or nil;
end

function SpecBars:Remember()
	local spec, slots = GetActiveSpec(), self:Read();
	if not spec or not slots then return end;
	ConsolePortSpecBars = ConsolePortSpecBars or {};
	local known = ConsolePortSpecBars[spec];
	local before = known and known.before;
	-- The game can lose a spec's bars. Keep the full set it had.
	if known and Count(known.slots) >= MIN_WIPED and Count(slots) * 2 < Count(known.slots) then
		before = known.slots;
	end
	ConsolePortSpecBars[spec] = { time = time(), slots = slots, before = before };
end

---------------------------------------------------------------
-- Copying
---------------------------------------------------------------
-- @return changes : slot -> entry of the first spec that the active spec has otherwise
-- @return count   : how many of them this spec is sure to know
function SpecBars:GetChanges()
	local spec, main = GetActiveSpec(), ConsolePortSpecBars and ConsolePortSpecBars[MAIN_SPEC];
	if not main or not spec or spec == MAIN_SPEC then return {}, 0 end;
	local changes, count = {}, 0;
	for slot, entry in pairs(main.slots) do
		local here = ReadSlot(slot)
		if ( here ~= false ) and PICKUP[entry.kind] and not IsSame(entry, here) then
			changes[slot] = entry;
			if ( entry.kind ~= 'spell' ) or IsSpellKnown(entry.id) then count = count + 1 end;
		end
	end
	return changes, count;
end

function SpecBars:Copy()
	if InCombatLockdown() or GetCursorInfo() then
		return CPAPI.Log('Skills can only be copied out of combat and with nothing on the cursor.')
	end
	local undo, copied = {}, 0;
	for slot, entry in pairs((self:GetChanges())) do
		local here = ReadSlot(slot) or false;
		if Place(slot, entry) then
			undo[slot], copied = here, copied + 1;
		end
	end
	ConsolePortSpecBars.copied = true;
	self:Queue()
	if ( copied == 0 ) then
		return CPAPI.Log('There was nothing to copy.')
	end
	self.undo, self.undoSpec = undo, GetActiveSpec();
	CPAPI.Popup('ConsolePort_SpecBars_Copied', {
		text = L('Copied %d skills from your first spec. Keep them?'):format(copied);
		button1 = L'Keep';
		button2 = L'Undo';
		timeout = 0;
		hideOnEscape = false;
		OnCancel = function(_, _, reason)
			if ( reason == 'clicked' ) then self:Undo() end;
		end;
	})
end

function SpecBars:Undo()
	if not self.undo or self.undoSpec ~= GetActiveSpec() then
		return CPAPI.Log('There is nothing to undo.')
	end
	if InCombatLockdown() or GetCursorInfo() then
		return CPAPI.Log('Skills can only be copied out of combat and with nothing on the cursor.')
	end
	for slot, entry in pairs(self.undo) do
		if not entry or not Place(slot, entry) then
			PickupAction(slot)
			ClearCursor()
		end
	end
	self.undo, ConsolePortSpecBars.copied = nil, nil;
	self:Queue()
end

function SpecBars:Ask()
	local _, count = self:GetChanges()
	if ( count == 0 ) then return false end;
	CPAPI.Popup('ConsolePort_SpecBars_Copy', {
		text = L('Your first spec has %d skills that this spec has elsewhere or not at all.\nPut them in the same places here? Skills this spec does not know are left out.'):format(count);
		button1 = L'Copy';
		button2 = L'Not now';
		timeout = 0;
		hideOnEscape = true;
		OnAccept = function() CPAPI.Next(self.Copy, self) end;
	})
	return true;
end

---------------------------------------------------------------
-- Events
---------------------------------------------------------------
function SpecBars:Queue()
	self.due = GetTime() + SETTLE_TIME;
	self:Show()
end

SpecBars:Hide()
SpecBars:SetScript('OnUpdate', function(self)
	if ( GetTime() < self.due ) or InCombatLockdown() then return end;
	self:Hide()
	self:Remember()
	if self.switched then
		self.switched = nil;
		if not ( ConsolePortSpecBars and ConsolePortSpecBars.copied ) then self:Ask() end;
	end
end)
SpecBars:SetScript('OnEvent', function(self, event)
	if ( event == 'ACTIVE_TALENT_GROUP_CHANGED' ) then self.switched = self.entered end;
	if ( event == 'PLAYER_ENTERING_WORLD' ) then self.entered = true end;
	if self.entered then self:Queue() end;
end)
for _, event in ipairs({'PLAYER_ENTERING_WORLD', 'ACTIONBAR_SLOT_CHANGED', 'ACTIVE_TALENT_GROUP_CHANGED'}) do
	SpecBars:RegisterEvent(event)
end

ConsolePort:AddSlashCommand('specbars', {
	function(option)
		if ( option == 'undo' ) then return SpecBars:Undo() end;
		if not SpecBars:Ask() then
			CPAPI.Log('Nothing to copy. Visit your first spec, then use this on the second one.')
		end
	end;
	desc = 'Copy the skills of your first spec to this one.';
	usage = { {'[undo]', 'string', 'Put this spec back as it was before copying.'} };
})
