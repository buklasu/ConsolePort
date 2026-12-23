if not CPAPI.IsCamelotVersion then return end;
local _, db = ...;

---------------------------------------------------------------
-- Interface style transitions (Forever)
---------------------------------------------------------------
local Transition = CPAPI.CreateEventHandler({'Frame', '$parentInterfaceTransition', ConsolePort}, {
	'INPUT_DEVICE_INTERFACE_TRANSITION';
})

function Transition:INPUT_DEVICE_INTERFACE_TRANSITION()
	db:TriggerEvent('OnNativeNavigationChanged', CPAPI.IsNativeNavigationActive())
end

---------------------------------------------------------------
-- Native gamepad targeting (Forever)
---------------------------------------------------------------
local CONTEXT = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore;
if not CONTEXT or not GamepadMode or not GamepadMode.RegisterTargetModifierStateChanged then return end;

local ANALOG_DEADZONE = 'GamepadTargetingAnalogDeadzone';
local TARGETING_NONE  = GamepadTargetingState.NONE;

local Targeting = CPAPI.DataHandler({})

local ActivateContext;
function ActivateContext()
	if InCombatLockdown() then
		return db:RunSafe(ActivateContext);
	end
	if not C_KeyBindings.IsBindingContextActive(CONTEXT) then
		C_KeyBindings.ActivateBindingContext(CONTEXT)
	end
end

function Targeting:OnHoldChanged(state)
	local held = ( state ~= TARGETING_NONE );
	if ( self.held == held ) then return end;
	self.held = held;
	db:TriggerEvent('OnAimHold', held)
	if not held then
		db.Radial:ReleaseStick('Camera', tonumber(GetCVar(ANALOG_DEADZONE)) or 0)
	end
end

function Targeting:OnHoldCancelled()
	self:OnHoldChanged(TARGETING_NONE)
end

function Targeting:OnNativeNavigationChanged()
	RunNextFrame(ActivateContext)
end

function Targeting:OnDataLoaded()
	ActivateContext()
	return CPAPI.BurnAfterReading;
end

GamepadMode.RegisterTargetModifierStateChanged(Targeting.OnHoldChanged, Targeting)
GamepadMode.RegisterTargetModifierStateCancelled(Targeting.OnHoldCancelled, Targeting)
db:RegisterCallback('OnNativeNavigationChanged', Targeting.OnNativeNavigationChanged, Targeting)

---------------------------------------------------------------
-- Target any unit (Forever)
---------------------------------------------------------------
local FILTER_ALL = C_GamepadTargeting and Enum.GamepadTargetingFilters and Enum.GamepadTargetingFilters.All;
if not FILTER_ALL then return end;

function Targeting:Begin(filter)
	C_GamepadTargeting.SetFilter(filter or FILTER_ALL)
	C_GamepadTargeting.Enable()
	self:OnHoldChanged(GamepadTargetingState.BOTH)
end

function Targeting:End()
	local picked = C_GamepadTargeting.Disable();
	self:OnHoldChanged(TARGETING_NONE)
	return picked;
end

db:Register('AimTargeting', Targeting)

local TAB_MACROS = { '/targetenemy', '/targetfriend' };

-- A button that doubles as a modifier only delivers taps, with no time for the
-- reticle to pick. A tap takes the unit in front of the camera, whatever is
-- targeted already, and keeps the target when that is still the one in front.
local TAP_UNITS  = { 'mouseover', 'softenemy', 'softfriend', 'softinteract' };
-- The engine sticks the soft target to a unit you attacked, and offers no new
-- friend while one is targeted. Then the pick is made again from scratch, in one
-- press; the old target comes back when there is nobody else.
local TAP_AGAIN  = '/cleartarget\n%s\n/targetlasttarget [@target,noexists]';
local TAP_COMBAT = '/target [@mouseover,harm,nodead]\n/stopmacro [@mouseover,harm,nodead]\n'
	.. TAP_AGAIN:format('/targetenemy');

local TargetAny = CreateFrame('Button', '$parentTargetAny', ConsolePort, 'SecureActionButtonTemplate')
TargetAny:RegisterForClicks('AnyDown', 'AnyUp')
TargetAny:SetAttribute('type', 'macro')
TargetAny:SetAttribute('useOnKeyDown', true)

function TargetAny:OnTabSettingChanged()
	self.tab = TAB_MACROS[db('trgtAnyTabTarget')] or '';
	self:SetAttribute('macrotext', self.tab)
end

function TargetAny:GetTapMacro()
	local hasTarget = UnitExists('target')
	for _, unit in ipairs(TAP_UNITS) do
		if ( UnitExists(unit) and not UnitIsUnit(unit, 'player') ) then
			if not ( hasTarget and UnitIsUnit(unit, 'target') ) then
				return '/target '..unit;
			elseif ( unit == 'mouseover' ) then
				return ''; -- still the one in front
			elseif ( unit == 'softenemy' ) then
				break;
			end
		end
	end
	if hasTarget then
		return TAP_AGAIN:format(UnitCanAttack('player', 'target') and '/targetenemy' or '/targetfriend');
	end
	return self.tab;
end

-- Modifier buttons press and release a binding in the same instant.
local function IsTapOnly()
	local keys = { GetBindingKey(db.Bindings.Custom.TargetAny) };
	for _, cvar in ipairs({ 'GamePadEmulateShift', 'GamePadEmulateCtrl', 'GamePadEmulateAlt' }) do
		local emulator = GetCVar(cvar)
		for _, key in ipairs(keys) do
			if ( key == emulator ) then return true end;
		end
	end
	return false;
end

TargetAny:SetScript('PreClick', function(self, _, down)
	if IsTapOnly() then
		if ( down and not InCombatLockdown() ) then
			self:SetAttribute('macrotext', self:GetTapMacro())
		end
		return;
	end
	if down then
		return Targeting:Begin(FILTER_ALL);
	end
	Targeting:End()
end)

-- Attributes are locked in combat, so the combat text goes in just before.
TargetAny:RegisterEvent('PLAYER_REGEN_DISABLED')
TargetAny:RegisterEvent('PLAYER_REGEN_ENABLED')
TargetAny:SetScript('OnEvent', function(self, event)
	local isFight = event == 'PLAYER_REGEN_DISABLED' and IsTapOnly();
	self:SetAttribute('macrotext', isFight and TAP_COMBAT or self.tab)
end)

db:RegisterSafeCallback('OnDataLoaded', TargetAny.OnTabSettingChanged, TargetAny)
db:RegisterSafeCallback('Settings/trgtAnyTabTarget', TargetAny.OnTabSettingChanged, TargetAny)
