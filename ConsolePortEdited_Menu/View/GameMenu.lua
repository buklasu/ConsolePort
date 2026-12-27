---------------------------------------------------------------
-- GameMenu.lua: Look of the game menu (ESC)
---------------------------------------------------------------
-- The buttons belong to Blizzard and to other addons. Only their
-- look, size and position change here: no scripts are replaced and
-- nothing is written to the buttons or to the menu itself, so that
-- Log Out and Exit Game stay untainted. The window is a frame of its
-- own, since the menu may not be resized in combat.

local env, db = CPAPI.GetEnv(...);
local GameMenu, Config = GameMenuFrame, GameMenuFrameConsolePort;
if not ( GameMenu and GameMenu.buttonPool and GameMenu.Layout ) then return end;

---------------------------------------------------------------
-- Consts
---------------------------------------------------------------
-- Sizes in pixels on a screen 800 pixels high, at the default scale.
local BASE_SCALE, DEFAULT_SCALE, SCREEN_UNITS = 768 / 800, 0.85, 768;
local BUTTON_WIDTH, BUTTON_HEIGHT, BUTTON_BLEED = 350, 48, 4;
local BUTTON_SPACING, GROUP_SPACING, SIDE_MARGIN = 5, 9, 20;
local TITLE_CENTER, LINE_OFFSET, TOP_MARGIN, BOTTOM_MARGIN = 31, 50, 58, 20;
local TITLE_SIZE, TEXT_SIZE  = 26, 25;
local SCREEN_MARGIN          = 10; -- the rivets reach out of the window
local HINT_BAR_HEIGHT        = 62; -- with the rivets on top of it
local BLIZZARD_WIDTH, BLIZZARD_HEIGHT = 200, 36;

local TITLE_COLOR    = CreateColor(1, 214 / 255, 110 / 255);
local LINE_COLOR     = CreateColor(191 / 255, 133 / 255, 74 / 255);
local SELECTED_COLOR = CreateColor(1, 232 / 255, 170 / 255);
local NORMAL_TEXTURE   = CPAPI.GetAsset([[Textures\Bronze\MenuButton.png]]);
local SELECTED_TEXTURE = CPAPI.GetAsset([[Textures\Bronze\MenuButton_Selected.png]]);

---------------------------------------------------------------
-- Window
---------------------------------------------------------------
local Panel = CreateFrame('Frame', 'ConsolePortGameMenuPanel', GameMenu);
env.GameMenuPanel = Panel;
Panel:SetIgnoreParentScale(true)
Panel:SetFrameLevel(GameMenu:GetFrameLevel())
Panel:EnableMouse(true)
Panel:SetAttribute('nodeignore', true) -- not a stop for the pad cursor
Panel:Hide()

-- The bronze line in the art sits inside of its frame, by this much.
Panel.Border = CreateFrame('Frame', nil, Panel, 'NineSlicePanelTemplate');
Panel.Border:SetPoint('TOPLEFT', -2, 4)
Panel.Border:SetPoint('BOTTOMRIGHT', 2, -22)
CPAPI.ApplyNineSlice(Panel.Border, CPAPI.Backdrops.Dropdown)

Panel.Title = Panel:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge');
Panel.Title:SetPoint('CENTER', Panel, 'TOP', 0, -TITLE_CENTER)
Panel.Title:SetText(MAINMENU_BUTTON)

Panel.Line = Panel:CreateTexture(nil, 'OVERLAY');
Panel.Line:SetSize(BUTTON_WIDTH, 1.5)
Panel.Line:SetPoint('TOP', 0, -LINE_OFFSET)
Panel.Line:SetColorTexture(LINE_COLOR:GetRGB())

---------------------------------------------------------------
-- Buttons
---------------------------------------------------------------
local Styles, Neighbors = setmetatable({}, {__mode = 'k'}), setmetatable({}, {__mode = 'k'});
local ButtonFont   = CreateFont('ConsolePortGameMenuFont');
local SelectedFont = CreateFont('ConsolePortGameMenuFontSelected');
local DisabledFont = CreateFont('ConsolePortGameMenuFontDisabled');

local function UpdateFonts(ratio)
	local file = GameFontHighlightLarge:GetFont();
	for font, color in pairs({
		[ButtonFont]   = WHITE_FONT_COLOR;
		[SelectedFont] = SELECTED_COLOR;
		[DisabledFont] = GRAY_FONT_COLOR;
	}) do
		font:SetFont(file, TEXT_SIZE * ratio, 'OUTLINE')
		font:SetTextColor(color:GetRGB())
		font:SetShadowColor(0, 0, 0, 1)
		font:SetShadowOffset(1, -1)
	end
	Panel.Title:SetFont(file, TITLE_SIZE, 'OUTLINE')
	Panel.Title:SetTextColor(TITLE_COLOR:GetRGB())
end

local function SetSelected(button, style, selected)
	if ( style.selected == selected ) then return end;
	style.selected = selected;
	style.Normal:SetShown(not selected)
	style.Selected:SetShown(selected)
	local font = selected and SelectedFont or ButtonFont;
	button:SetNormalFontObject(font)
	button:SetHighlightFontObject(font)
end

local function SetNativeArtShown(button, style, shown)
	for _, region in ipairs({ button:GetRegions() }) do
		if ( region:IsObjectType('Texture') and region ~= style.Normal and region ~= style.Selected ) then
			region:SetAlpha(shown and 1 or 0)
		end
	end
end

local function StyleButton(button, ratio)
	local style = Styles[button];
	if not style then
		style = {
			Normal   = button:CreateTexture(nil, 'BACKGROUND', nil, 1);
			Selected = button:CreateTexture(nil, 'BACKGROUND', nil, 2);
		};
		style.Normal:SetTexture(NORMAL_TEXTURE)
		style.Selected:SetTexture(SELECTED_TEXTURE)
		-- The pad cursor would copy the original highlight on top.
		button:SetAttribute('nodeignoremime', true)
		Styles[button] = style;
	end
	local bleed = BUTTON_BLEED * ratio;
	for _, texture in pairs({ style.Normal, style.Selected }) do
		texture:ClearAllPoints()
		texture:SetPoint('TOPLEFT', -bleed, bleed)
		texture:SetPoint('BOTTOMRIGHT', bleed, -bleed)
	end
	local enabled = button:IsEnabled();
	style.Normal:SetDesaturated(not enabled)
	style.active, style.selected = true, nil;
	SetNativeArtShown(button, style, false)
	SetSelected(button, style, false)
	button:SetDisabledFontObject(DisabledFont)
	button:SetSize(BUTTON_WIDTH * ratio, BUTTON_HEIGHT * ratio)
end

-- Back to Blizzard's look, for when the game menu is turned off in settings.
local function ResetButton(button, style)
	style.active, style.selected = nil, nil;
	style.Normal:Hide()
	style.Selected:Hide()
	SetNativeArtShown(button, style, true)
	button:SetAttribute('nodeignoremime', nil)
	button:SetNormalFontObject(GameFontHighlightLarge)
	button:SetHighlightFontObject(GameFontHighlightLarge)
	button:SetDisabledFontObject(GameFontDisableLarge)
	button:SetSize(BLIZZARD_WIDTH, BLIZZARD_HEIGHT)
	Styles[button] = nil;
end

---------------------------------------------------------------
-- Order
---------------------------------------------------------------
local function IsMenuButton(frame)
	return not frame:IsForbidden() and frame:IsObjectType('Button')
		and frame:IsShown() and ( frame:GetText() or '' ) ~= '';
end

local function FindEntry(list, button)
	for i, entry in ipairs(list) do
		if ( entry.button == button ) then
			return i;
		end
	end
end

local function GetNativeButtons()
	local list, isNative = {}, {};
	for button in GameMenu.buttonPool:EnumerateActive() do
		isNative[button] = true;
		if ( button.layoutIndex and button:IsShown() ) then
			tinsert(list, { button = button, index = button.layoutIndex, gap = not not button.topPadding })
		end
	end
	table.sort(list, function(a, b) return a.index < b.index end)
	return list, isNative;
end

-- Below Shop, or below Options where there is no shop.
local function GetConfigPosition(list)
	local position = 0;
	for i, entry in ipairs(list) do
		local text = entry.button:GetText();
		if ( text == BLIZZARD_STORE ) then
			return i;
		elseif ( text == GAMEMENU_OPTIONS ) then
			position = i;
		end
	end
	return position;
end

local function GetButtons()
	local list, isNative = GetNativeButtons();
	local known, position, gap = { [Config] = true }, GetConfigPosition(list), true;

	local function Add(button)
		if not button or not IsMenuButton(button) then return end;
		position = position + 1;
		tinsert(list, position, { button = button, gap = gap })
		known[button], gap = true, false;
	end

	Add(EllesmereUI_GameMenuButton)
	Add(Config)
	Add(EllesmereUI_UnlockMenuButton)
	Add(EllesmereUI_ReloadMenuButton)

	-- Buttons from any other addon stay below the button they were attached to.
	local last = Config;
	for _, child in ipairs({ GameMenu:GetChildren() }) do
		if ( not isNative[child] and not known[child] and IsMenuButton(child) ) then
			local _, anchor = child:GetPoint(1);
			if ( anchor and anchor ~= Panel ) then
				Neighbors[child] = anchor;
			end
			local index = FindEntry(list, Neighbors[child]) or FindEntry(list, last) or #list;
			tinsert(list, index + 1, { button = child })
			last = Neighbors[child] and last or child;
		end
	end
	return list;
end

---------------------------------------------------------------
-- Layout
---------------------------------------------------------------
local function GetHintBarHeight()
	local bar = db.UIHandle and db.UIHandle.HintBar;
	return bar and bar:GetEffectiveScale() * HINT_BAR_HEIGHT or 0;
end

function Panel:Update()
	self.dirty = nil;
	-- Below the buttons, art included.
	self:SetFrameLevel(GameMenu:GetFrameLevel())
	self.Border:SetFrameLevel(GameMenu:GetFrameLevel())

	local list, height = GetButtons(), TOP_MARGIN;
	for i, entry in ipairs(list) do
		if ( i > 1 ) then
			height = height + BUTTON_SPACING + ( entry.gap and GROUP_SPACING or 0 );
		end
		entry.offset = height;
		height = height + BUTTON_HEIGHT;
	end
	height = height + BOTTOM_MARGIN;

	-- Shrink everything together when the list is too long for the screen.
	local hintBar = GetHintBarHeight();
	local scale = min(
		BASE_SCALE * db('gameMenuScale') / DEFAULT_SCALE,
		(SCREEN_UNITS - hintBar) / (height + 2 * SCREEN_MARGIN)
	);
	local centered = (SCREEN_UNITS / scale - height) / 2;
	self:SetScale(scale)
	self:SetSize(BUTTON_WIDTH + 2 * SIDE_MARGIN, height)
	self:ClearAllPoints()
	self:SetPoint('BOTTOM', UIParent, 'BOTTOM', 0, max(centered, hintBar / scale + SCREEN_MARGIN))

	local ratio = scale / GameMenu:GetEffectiveScale();
	UpdateFonts(ratio)
	for _, entry in ipairs(list) do
		StyleButton(entry.button, ratio)
		entry.button:ClearAllPoints()
		entry.button:SetPoint('TOP', self, 'TOP', 0, -entry.offset * ratio)
	end

	GameMenu.Border:Hide()
	GameMenu.Header:Hide()
end

-- The button under the pad cursor, or under the mouse.
function Panel:UpdateSelection()
	local node = ConsolePort:IsCursorActive() and ConsolePort:GetCursorNode();
	for button, style in pairs(Styles) do
		if style.active then
			local selected = button:IsVisible() and button:IsEnabled()
				and ( node and node == button or not node and button:IsMouseOver() );
			SetSelected(button, style, not not selected)
		end
	end
end

-- Other addons move the buttons in the same layout pass, some of them
-- later than this one, so the final word comes right before drawing.
Panel:SetScript('OnUpdate', function(self)
	if self.dirty then
		self:Update()
	end
	self:UpdateSelection()
end)

local function OnMenuChanged()
	if env:IsGameMenuEnabled() then
		Panel.dirty = true;
		Panel:Show()
	elseif Panel:IsShown() then
		Panel:Hide()
		for button, style in pairs(CopyTable(Styles, true)) do
			ResetButton(button, style)
		end
		GameMenu.Border:Show()
		GameMenu.Header:Show()
		Config:SetDefaultPoint()
	end
end

hooksecurefunc(GameMenu, 'Layout', OnMenuChanged)
GameMenu:HookScript('OnShow', OnMenuChanged)
db:RegisterCallback('Settings/gameMenuScale', OnMenuChanged)
