--!optimize 2

--[[
	Example bindings for one NES controller with the Input Action System: keyboard, gamepad and on-screen
	buttons, which show while touch is the preferred input.

	Keyboard: arrows or WASD, X = A, Z = B, Enter = Start, right Shift = Select
	Gamepad: D-pad or left stick, A = A, X = B, R1 = Start, L1 = Select

	Side Effects
		Turns off Roblox's own touch controls, which would cover the buttons.
]]

const GuiService = game:GetService("GuiService")
const UserInputService = game:GetService("UserInputService")

-- Above the default character and camera controls, which must not see the game's keys
const Priority = 3000
const LeftSide = 0
const RightSide = 1

-- Mask: the controller bit for Console.SetButton. Position and Size: the touch button's place in a square as high as
-- the screen at its left or right edge
const Buttons = {
	{ Name = "A", Mask = 0x01, Keys = { Enum.KeyCode.X, Enum.KeyCode.ButtonA }, Side = RightSide, Position = Vector2.new(0.86, 0.62), Size = 0.18 },
	{ Name = "B", Mask = 0x02, Keys = { Enum.KeyCode.Z, Enum.KeyCode.ButtonX }, Side = RightSide, Position = Vector2.new(0.65, 0.72), Size = 0.18 },
	{ Name = "Select", Mask = 0x04, Keys = { Enum.KeyCode.RightShift, Enum.KeyCode.ButtonL1 }, Side = LeftSide, Position = Vector2.new(0.16, 0.3), Size = 0.12 },
	{ Name = "Start", Mask = 0x08, Keys = { Enum.KeyCode.Return, Enum.KeyCode.ButtonR1 }, Side = RightSide, Position = Vector2.new(0.84, 0.3), Size = 0.12 },
	{ Name = "Up", Mask = 0x10, Keys = { Enum.KeyCode.Up, Enum.KeyCode.W, Enum.KeyCode.DPadUp, Enum.KeyCode.Thumbstick1Up }, Side = LeftSide, Position = Vector2.new(0.24, 0.53), Size = 0.15 },
	{ Name = "Down", Mask = 0x20, Keys = { Enum.KeyCode.Down, Enum.KeyCode.S, Enum.KeyCode.DPadDown, Enum.KeyCode.Thumbstick1Down }, Side = LeftSide, Position = Vector2.new(0.24, 0.83), Size = 0.15 },
	{ Name = "Left", Mask = 0x40, Keys = { Enum.KeyCode.Left, Enum.KeyCode.A, Enum.KeyCode.DPadLeft, Enum.KeyCode.Thumbstick1Left }, Side = LeftSide, Position = Vector2.new(0.09, 0.68), Size = 0.15 },
	{ Name = "Right", Mask = 0x80, Keys = { Enum.KeyCode.Right, Enum.KeyCode.D, Enum.KeyCode.DPadRight, Enum.KeyCode.Thumbstick1Right }, Side = LeftSide, Position = Vector2.new(0.39, 0.68), Size = 0.15 },
}

const function NewTouchArea(Side: number, Parent: Instance): Frame
	const Area = Instance.new("Frame")
	Area.Name = if Side == LeftSide then "Left" else "Right"
	Area.BackgroundTransparency = 1
	Area.SizeConstraint = Enum.SizeConstraint.RelativeYY
	Area.Size = UDim2.fromScale(1, 1)
	Area.AnchorPoint = Vector2.new(Side, 0)
	Area.Position = UDim2.fromScale(Side, 0)
	Area.Parent = Parent

	return Area
end

const function NewTouchButton(Name: string, Position: Vector2, Size: number, Parent: Instance): TextButton
	const Button = Instance.new("TextButton")
	Button.Name = Name
	Button.Text = Name
	Button.TextScaled = true
	Button.TextColor3 = Color3.new(1, 1, 1)
	Button.BackgroundColor3 = Color3.new(0.2, 0.2, 0.2)
	Button.BackgroundTransparency = 0.4
	Button.AnchorPoint = Vector2.new(0.5, 0.5)
	Button.Position = UDim2.fromScale(Position.X, Position.Y)
	Button.Size = UDim2.fromScale(Size, Size)

	const Corner = Instance.new("UICorner")
	Corner.CornerRadius = UDim.new(0.5, 0)
	Corner.Parent = Button
	Button.Parent = Parent

	return Button
end

-- SetButton(Mask, Pressed) is called on every change
const function NewControls(PlayerGui: Instance, SetButton: (Mask: number, Pressed: boolean) -> ())
	const Context = Instance.new("InputContext")
	Context.Name = "NesController"
	Context.Priority = Priority
	Context.Sink = true

	const TouchButtons = Instance.new("ScreenGui")
	TouchButtons.Name = "NesTouchButtons"
	TouchButtons.DisplayOrder = 1
	TouchButtons.ResetOnSpawn = false
	TouchButtons.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	const LeftArea = NewTouchArea(LeftSide, TouchButtons)
	const RightArea = NewTouchArea(RightSide, TouchButtons)

	for _, Button in Buttons do
		const Action = Instance.new("InputAction")
		Action.Name = Button.Name

		for _, Key in Button.Keys do
			const Binding = Instance.new("InputBinding")
			Binding.Name = Key.Name
			Binding.KeyCode = Key
			Binding.Parent = Action
		end

		const TouchBinding = Instance.new("InputBinding")
		TouchBinding.Name = "Touch"
		TouchBinding.UIButton = NewTouchButton(Button.Name, Button.Position, Button.Size, if Button.Side == LeftSide then LeftArea else RightArea)
		TouchBinding.Parent = Action

		Action.StateChanged:Connect(function(Pressed: boolean)
			SetButton(Button.Mask, Pressed)
		end)
		Action.Parent = Context
	end

	const function UpdateTouchButtons()
		TouchButtons.Enabled = UserInputService.PreferredInput == Enum.PreferredInput.Touch
	end

	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(UpdateTouchButtons)
	UpdateTouchButtons()
	Context.Parent = TouchButtons
	TouchButtons.Parent = PlayerGui
	GuiService.TouchControlsEnabled = false
end

return NewControls
