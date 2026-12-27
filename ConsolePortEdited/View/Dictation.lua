---------------------------------------------------------------
-- Dictation in every text field
---------------------------------------------------------------
-- 'My Steam Deck Gets Me' types what is said into whichever text
-- field has focus, and announces itself with key signals that type
-- nothing. This makes any focused field behave like a conversation
-- in PortalShop: a click picks a word, speech replaces it, and the
-- pad confirms, erases, fixes and undoes.
-- Nothing is hooked on the voice addon, and fields that already
-- listen to the pad on their own are left alone.

local _, db = ...; local L = db.Locale;
local VOICE_ADDON   = 'MySteamDeckGetsMe';
local VOICE_BUTTON  = 'WowVoiceCTRLSHIFTF10';
local CHAT_FIELD    = '^ChatFrame%d+EditBox$';
local HYPERLINK     = '|c[^|]*|H[^|]*|h[^|]*|h|r$';
local HOLD_TIME     = 0.5;  -- hold erase to clear everything
local SETTLE_TIME   = 0.35; -- no new letters: the sentence is in
local MAX_UNDO      = 30;
local BAR_HEIGHT    = 28;

local CONFIRM, ERASE, FIX, UNDO = 'PAD3', 'PAD2', 'PAD4', 'PADDLEFT';
local IGNORE_FIELDS = { WowVoiceBox = true, WowVoiceCatcher = true };

local IsAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded;
local GetCurrentKeyBoardFocus, GetTime, strtrim = GetCurrentKeyBoardFocus, GetTime, strtrim;

---------------------------------------------------------------
local Dictation = Mixin(CreateFrame('Frame', '$parentDictation', ConsolePort), CPPropagationMixin)
---------------------------------------------------------------
db:Register('Dictation', Dictation)
Dictation.hooked = setmetatable({}, {__mode = 'k'});
Dictation.undo   = setmetatable({}, {__mode = 'k'});

---------------------------------------------------------------
-- Text helpers (byte offsets, as the edit box API uses)
---------------------------------------------------------------
-- @return from, to : the word around an offset, without punctuation
local function GetWordAt(text, at)
	local from, to = at, at;
	while from > 0 and not text:sub(from, from):find('%s') do from = from - 1 end
	while to < #text and not text:sub(to + 1, to + 1):find('%s') do to = to + 1 end
	while to > from and text:sub(to, to):find('[%.,!%?:;]') do to = to - 1 end
	while from < to and text:sub(from + 1, from + 1):find('[%("]') do from = from + 1 end
	if ( to > from ) then
		return from, to;
	end
end

local function GetLastWord(text)
	local length = #text:gsub('%s+$', '');
	if ( length > 0 ) then
		return GetWordAt(text, length)
	end
end

-- @return from : start of the character or link that ends at an offset
local function GetPreviousOffset(text, at)
	local link = text:sub(1, at):find(HYPERLINK);
	if link then
		return link - 1;
	end
	local from = max(0, at - 1);
	while from > 0 and text:sub(from + 1, from + 1):find('[\128-\191]') do from = from - 1 end
	return from;
end

-- Speech arrives as a sentence of its own ('Portal.'), so it is fitted
-- to where it lands.
local function FitSpeech(chunk, head, tail, word, isProse)
	chunk = strtrim(chunk)
	if tail:find('%S') then
		if not ( word and word:find('[%.!%?]$') ) then
			chunk = chunk:gsub('[%.!%?]+$', '')
		end
	elseif not isProse then
		chunk = chunk:gsub('[%.!%?,]+$', '')
	end
	if ( word and word:find('^%l') and chunk:find('^%u%l') ) then
		chunk = chunk:sub(1, 1):lower() .. chunk:sub(2);
	end
	if ( not word and chunk ~= '' and head:find('[^%s%("]$') ) then
		chunk = ' ' .. chunk;
	end
	return chunk;
end

---------------------------------------------------------------
-- Field state
---------------------------------------------------------------
local function IsChatField(field)
	local name = field:GetName();
	return not not ( name and name:match(CHAT_FIELD) );
end

function Dictation:IsAvailable()
	return db('dictationEnable') and ( _G[VOICE_BUTTON] or IsAddOnLoaded(VOICE_ADDON) ) and true or false;
end

function Dictation:IsValidField(field)
	if ( not field or field:IsForbidden() or field:IsAnchoringRestricted() ) then return false end;
	if IGNORE_FIELDS[field:GetName() or ''] then return false end;
	if field:GetScript('OnGamePadButtonDown') then return false end;
	if ( ConsolePortKeyboard and ConsolePortKeyboard:IsShown() ) then return false end;
	return true;
end

function Dictation:GetText()
	local text = self.field:GetText() or '';
	if CPAPI.IsSecret(text) then
		return '';
	end
	return text;
end

function Dictation:IsProse()
	return IsChatField(self.field) or self.field:IsMultiLine();
end

function Dictation:PushUndo(text)
	local stack = self.undo[self.field] or {};
	self.undo[self.field] = stack;
	if ( stack[#stack] ~= text ) then
		stack[#stack + 1] = text;
	end
	if ( #stack > MAX_UNDO ) then
		tremove(stack, 1)
	end
end

function Dictation:Put(text, cursor)
	local field = self.field;
	field:SetText(text)
	field:SetCursorPosition(cursor)
	self.last, self.picked = self:GetText(), nil;
	-- Search fields only react to what the player types.
	if not IsChatField(field) then
		CPAPI.Next(ExecuteFrameScript, field, 'OnTextChanged', true)
	end
end

---------------------------------------------------------------
-- Editing
---------------------------------------------------------------
function Dictation:Pick(from, to)
	if not from then
		self.picked = nil;
		return;
	end
	self.picked = { from = from, to = to, text = self:GetText() };
	self.field:HighlightText(from, to)
end

function Dictation:PickAtCursor()
	if not self.field or not self.field:HasFocus() then return end;
	local text, at = self:GetText(), self.field:GetCursorPosition() or 0;
	if ( at >= #text ) then
		return self:Pick(nil);
	end
	self:Pick(GetWordAt(text, at))
end

function Dictation:Fix()
	self:Settle()
	if not self.picked then
		self:Pick(GetLastWord(self:GetText()))
	end
	self:SetPhase(self.picked and 'fix' or nil)
end

function Dictation:Erase()
	self:Settle()
	local text, picked = self:GetText(), self.picked;
	local from, to;
	if picked then
		from, to = picked.from, picked.to;
	else
		to   = min(self.field:GetCursorPosition() or #text, #text);
		from = GetPreviousOffset(text, to);
	end
	if ( to <= from ) then return end;
	local head, tail = text:sub(1, from), text:sub(to + 1);
	-- One space is enough where the word was.
	if ( picked and ( head == '' or head:find('%s$') ) ) then
		tail = tail:gsub('^%s+', '');
	end
	if ( picked and tail:find('^[%.,!%?:;]') ) then
		head = head:gsub('%s+$', '');
	end
	self:PushUndo(text)
	self:Put(head .. tail, #head)
	self:SetPhase(nil)
end

function Dictation:Clear()
	self:Settle()
	self:PushUndo(self:GetText())
	self:Put('', 0)
	self:SetPhase(nil)
end

function Dictation:Undo()
	self:Settle()
	local stack, text = self.undo[self.field], self:GetText();
	while stack and #stack > 0 do
		local previous = tremove(stack);
		if ( previous ~= text ) then
			self:Put(previous, #previous)
			break;
		end
	end
	self:SetPhase(nil)
end

function Dictation:Leave()
	local field = self.field;
	if IsChatField(field) then
		ExecuteFrameScript(field, 'OnEscapePressed')
	else
		field:ClearFocus()
	end
end

function Dictation:Confirm()
	self:Settle()
	local field = self.field;
	if field:IsMultiLine() then
		return field:ClearFocus()
	end
	self.undo[field] = nil;
	ExecuteFrameScript(field, 'OnEnterPressed')
	if ( field:HasFocus() and not IsChatField(field) ) then
		field:ClearFocus()
	end
end

---------------------------------------------------------------
-- Speech
---------------------------------------------------------------
-- Where the next words go: over the picked word, else at the end.
function Dictation:Prepare()
	self:Settle()
	local field, text = self.field, self:GetText();
	local picked = self.picked;
	if picked then
		field:HighlightText(picked.from, picked.to)
		self.speech = {
			text = text;
			head = text:sub(1, picked.from);
			tail = text:sub(picked.to + 1);
			word = text:sub(picked.from + 1, picked.to);
		};
	else
		field:HighlightText(0, 0)
		field:SetCursorPosition(#text)
		self.speech = { text = text, head = text, tail = '' };
	end
end

-- The words are in: fit them to the text around them.
function Dictation:Settle()
	local speech = self.speech;
	if not speech then return end;
	self.speech = nil;

	local text, head, tail = self:GetText(), speech.head, speech.tail;
	if ( text == speech.text ) then return end;
	self:PushUndo(speech.text)
	self.picked, self.last = nil, text;
	if ( #text < #head + #tail
		or text:sub(1, #head) ~= head
		or text:sub(#text - #tail + 1) ~= tail ) then return end;

	local chunk = FitSpeech(text:sub(#head + 1, #text - #tail), head, tail, speech.word, self:IsProse());
	local fitted = head .. chunk .. tail;
	if ( fitted ~= text ) then
		self:Put(fitted, #head + #chunk)
	end
end

local Signals = {
	F4  = function(self) self:Prepare() end; -- about to type
	F5  = function(self) self:Settle() self:SetPhase(nil) end; -- typed
	F7  = function(self) self:Fix() end;
	F8  = function(self) self:Prepare() end; -- about to type a word again
	F9  = function(self) self:Settle() self:SetPhase(nil) end; -- word typed
	F10 = function(self) self:Prepare() self:SetPhase('listen') end;
	F11 = function(self) self:SetPhase('work') end;
	F12 = function(self) self:Settle() self:SetPhase(nil) end;
};

local function OnFieldKeyDown(field, key)
	if ( field ~= Dictation.field or not Signals[key] ) then return end;
	if ( IsShiftKeyDown() and IsControlKeyDown() ) then
		Signals[key](Dictation)
	end
end

---------------------------------------------------------------
-- Status bar
---------------------------------------------------------------
local Bar = CreateFrame('Frame', nil, Dictation, BackdropTemplateMixin and 'BackdropTemplate' or nil);
Bar:SetFrameStrata('TOOLTIP')
Bar:SetHeight(BAR_HEIGHT)
Bar:SetClampedToScreen(true)
Bar:EnableMouse(false)
Bar:SetBackdrop({
	bgFile   = [[Interface\Buttons\WHITE8X8]];
	edgeFile = [[Interface\Buttons\WHITE8X8]];
	edgeSize = 1;
})
Bar:SetBackdropColor(0.07, 0.06, 0.05, 0.94)
Bar:SetBackdropBorderColor(191 / 255, 133 / 255, 74 / 255, 1)
Bar.Text = Bar:CreateFontString(nil, 'ARTWORK', 'GameFontHighlight')
Bar.Text:SetPoint('CENTER')

local function GetTalkButton()
	return type(WowVoiceSetup) == 'table' and WowVoiceSetup.button or 'R4';
end

function Dictation:GetStatusText()
	if ( self.phase == 'listen' ) then
		return RED_FONT_COLOR:WrapTextInColorCode(L'Listening...');
	elseif ( self.phase == 'work' ) then
		return NORMAL_FONT_COLOR:WrapTextInColorCode(L'Writing it down...');
	elseif ( self.phase == 'fix' ) then
		return NORMAL_FONT_COLOR:WrapTextInColorCode(L('Hold %s and say it again', GetTalkButton()));
	elseif ( self:GetText() == '' ) then
		return NORMAL_FONT_COLOR:WrapTextInColorCode(L('Hold %s and speak', GetTalkButton()));
	end
	local device = db('Gamepad/Active');
	local function hint(button, text)
		return ('%s %s'):format(device and device:GetHotkeyStringForButton(button) or '', text);
	end
	return table.concat({
		hint(CONFIRM, self.field:IsMultiLine() and DONE or L'Confirm');
		hint(ERASE,   L'Erase, hold: all');
		hint(FIX,     L'Fix');
		hint(UNDO,    L'Undo');
	}, '   ');
end

function Dictation:UpdateBar()
	Bar.Text:SetText(self:GetStatusText())
	Bar:SetWidth(Bar.Text:GetStringWidth() + 24)
end

function Dictation:AnchorBar()
	local field  = self.field;
	local bottom = field:GetBottom();
	local isLow  = not bottom or bottom * field:GetEffectiveScale() < 2 * BAR_HEIGHT * Bar:GetEffectiveScale();
	Bar:ClearAllPoints()
	if isLow then
		Bar:SetPoint('BOTTOMLEFT', field, 'TOPLEFT', 0, 8)
	else
		Bar:SetPoint('TOPLEFT', field, 'BOTTOMLEFT', 0, -8)
	end
end

function Dictation:SetPhase(phase)
	self.phase = phase;
	self:UpdateBar()
end

---------------------------------------------------------------
-- Pad input
---------------------------------------------------------------
local Commands = {
	[CONFIRM] = Dictation.Confirm;
	[FIX]     = Dictation.Fix;
	[UNDO]    = Dictation.Undo;
	[ERASE]   = function(self)
		if ( self:GetText() == '' ) then
			return self:Leave()
		end
		local token = {};
		self.eraseHeld = token;
		C_Timer.After(HOLD_TIME, function()
			if ( self.eraseHeld ~= token ) then return end;
			self.eraseHeld = nil;
			if self.field then
				self:Clear()
			end
		end)
	end;
};

-- Any other button is passed on, and propagation is restored right
-- away, so that combat cannot start with the pad blocked.
function Dictation:Consume(isHandled)
	self:SetPropagation(not isHandled)
	if isHandled then
		CPAPI.Next(self.SetPropagation, self, true)
	end
end

function Dictation:OnGamePadButtonDown(button)
	local command = not InCombatLockdown() and self.field and Commands[button];
	self:Consume(not not command)
	if command then
		command(self)
	end
end

function Dictation:OnGamePadButtonUp(button)
	local isErase = button == ERASE and self.eraseHeld;
	self.eraseHeld = nil;
	self:Consume(not InCombatLockdown() and not not Commands[button])
	if ( isErase and self.field ) then
		self:Erase()
	end
end

---------------------------------------------------------------
-- Focus tracking
---------------------------------------------------------------
function Dictation:SetListening(enabled)
	if not InCombatLockdown() then
		self:EnableGamePadButton(enabled)
	end
end

function Dictation:SetField(field)
	if ( self.field == field ) then return end;
	self.field, self.picked, self.speech, self.eraseHeld, self.phase = field, nil, nil, nil, nil;
	self:SetListening(not not field)
	Bar:SetShown(not not field)
	if not field then return end;
	if not self.hooked[field] then
		self.hooked[field] = true;
		field:HookScript('OnKeyDown', OnFieldKeyDown)
	end
	self.last = self:GetText();
	self:AnchorBar()
	self:UpdateBar()
end

function Dictation:OnUpdate()
	local focus = GetCurrentKeyBoardFocus();
	if ( focus ~= self.field ) then
		self:SetField(focus and self:IsAvailable() and self:IsValidField(focus) and focus or nil)
	end
	if not self.field then return end;
	if not self:IsValidField(self.field) then
		return self:SetField(nil);
	end
	local text = self:GetText();
	if ( text ~= self.last ) then
		self.last, self.changedAt = text, GetTime();
		if ( self.picked and self.picked.text ~= text ) then
			self.picked = nil;
		end
		self:UpdateBar()
	elseif ( self.speech and self.speech.text ~= text and GetTime() - self.changedAt > SETTLE_TIME ) then
		self:Settle()
		self:SetPhase(nil)
	end
end

function Dictation:OnEvent(event, button)
	local field = self.field;
	if not field then return end;
	if ( event == 'GLOBAL_MOUSE_UP' ) then
		if ( button == 'LeftButton' and field:IsMouseOver() ) then
			-- The game places its own cursor first.
			CPAPI.Next(self.PickAtCursor, self)
		end
	elseif ( event == 'GLOBAL_MOUSE_DOWN' ) then
		-- A click in the world is back to the game.
		local foci = GetMouseFoci and GetMouseFoci() or { GetMouseFocus and GetMouseFocus() };
		if ( not foci[1] or foci[1] == WorldFrame ) then
			field:ClearFocus()
		end
	elseif ( event == 'PLAYER_REGEN_DISABLED' ) then
		self:SetPropagation(true)
	elseif ( event == 'PLAYER_REGEN_ENABLED' ) then
		self:SetListening(true)
	end
end

Dictation:SetPropagateKeyboardInput(true)
Dictation:SetScript('OnGamePadButtonDown', Dictation.OnGamePadButtonDown)
Dictation:SetScript('OnGamePadButtonUp', Dictation.OnGamePadButtonUp)
Dictation:SetScript('OnUpdate', Dictation.OnUpdate)
Dictation:SetScript('OnEvent', Dictation.OnEvent)
Dictation:SetFrameStrata('FULLSCREEN_DIALOG')
Dictation:EnableGamePadButton(false) -- giving it the script turns it on
Bar:Hide()
for _, event in ipairs({'GLOBAL_MOUSE_DOWN', 'GLOBAL_MOUSE_UP', 'PLAYER_REGEN_DISABLED', 'PLAYER_REGEN_ENABLED'}) do
	if CPAPI.IsEventValid(event) then
		Dictation:RegisterEvent(event)
	end
end
