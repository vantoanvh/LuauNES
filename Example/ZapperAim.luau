--!optimize 2

--[[
	Example Zapper mapping: the mouse or a touch aims at the picture and its button pulls the trigger.
	Aiming outside the picture points the Zapper off-screen.
]]

const GuiService = game:GetService("GuiService")

const ScreenWidth = 256
const ScreenHeight = 240

const function NewAction(Name: string, Type: Enum.InputActionType, Keys: { Enum.KeyCode }, Parent: Instance): InputAction
	const Action = Instance.new("InputAction")
	Action.Name = Name
	Action.Type = Type

	for _, Key in Keys do
		const Binding = Instance.new("InputBinding")
		Binding.Name = Key.Name
		Binding.KeyCode = Key
		Binding.Parent = Action
	end

	Action.Parent = Parent

	return Action
end

-- Picture shows the console's screen; SetZapper(X, Y, Trigger) is called on every change
const function NewZapperAim(Picture: ImageLabel, SetZapper: (X: number?, Y: number?, Trigger: boolean) -> ())
	const Context = Instance.new("InputContext")
	Context.Name = "NesZapper"
	const Aim = NewAction("Aim", Enum.InputActionType.ViewportPosition, { Enum.KeyCode.MousePosition, Enum.KeyCode.TouchPosition }, Context)
	const Trigger = NewAction("Trigger", Enum.InputActionType.Bool, { Enum.KeyCode.MouseLeftButton, Enum.KeyCode.Touch }, Context)

	const function Update()
		-- Viewport positions start at the top of the screen, GUI positions below the top bar
		const PicturePosition = Picture.AbsolutePosition + GuiService:GetGuiInset()
		const Position = (Aim:GetState() - PicturePosition) / Picture.AbsoluteSize
		const IsOnScreen = Position.X >= 0 and Position.X < 1 and Position.Y >= 0 and Position.Y < 1

		if IsOnScreen then
			SetZapper(Position.X * ScreenWidth // 1, Position.Y * ScreenHeight // 1, Trigger:GetState())
		else
			SetZapper(nil, nil, Trigger:GetState())
		end
	end

	Aim.StateChanged:Connect(Update)
	Trigger.StateChanged:Connect(Update)
	Context.Parent = Picture
end

return NewZapperAim
