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
-- reticle to pick. With a hostile target, a tap moves on to the next enemy.
-- Otherwise it takes the unit in front of the camera: enemies first, friends
-- only out of combat. Tab targeting is the fallback. Keep it under 255 letters.
local SOFT_MACRO = table.concat({
	'/targetenemy [@target,harm,nodead]';
	'/stopmacro [@target,harm,nodead]';
	'/target [@softenemy,exists,nodead][nocombat,@softfriend,exists][nocombat,@softinteract,exists]';
	'/stopmacro [@target,harm,nodead][nocombat,@target,exists]';
	'%s';
}, '\n');

local TargetAny = CreateFrame('Button', '$parentTargetAny', ConsolePort, 'SecureActionButtonTemplate')
TargetAny:RegisterForClicks('AnyDown', 'AnyUp')
TargetAny:SetAttribute('type', 'macro')
TargetAny:SetAttribute('useOnKeyDown', true)

function TargetAny:OnTabSettingChanged()
	self.macro = SOFT_MACRO:format(TAB_MACROS[db('trgtAnyTabTarget')] or '')
	self:SetAttribute('macrotext', self.macro)
end

-- The engine offers no new friendly soft target while a target is held, so a tap
-- drops the old one and lets the engine lock the unit in front of the camera.
local FORCE_CVAR, FORCE_FRIEND, FORCE_TIME = 'SoftTargetForce', '2', 0.3;
local forceRestore;

function TargetAny:SwapTarget()
	self:SetAttribute('macrotext', '/cleartarget')
	if forceRestore then return end;
	forceRestore = GetCVar(FORCE_CVAR) or '0';
	SetCVar(FORCE_CVAR, FORCE_FRIEND)
	C_Timer.After(FORCE_TIME, function()
		SetCVar(FORCE_CVAR, forceRestore)
		forceRestore = nil;
	end)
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
		if ( down and not InCombatLockdown() and UnitExists('target') ) then
			self:SwapTarget()
		end
		return;
	end
	if down then
		return Targeting:Begin(FILTER_ALL);
	end
	Targeting:End()
end)

TargetAny:SetScript('PostClick', function(self, _, down)
	if ( down and not InCombatLockdown() ) then
		self:SetAttribute('macrotext', self.macro)
	end
end)

db:RegisterSafeCallback('OnDataLoaded', TargetAny.OnTabSettingChanged, TargetAny)
db:RegisterSafeCallback('Settings/trgtAnyTabTarget', TargetAny.OnTabSettingChanged, TargetAny)
