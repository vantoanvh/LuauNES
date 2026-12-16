--!optimize 2

--[[
	Shows a console's frame buffer: owns one 256x240 EditableImage.

	Usage
		local Screen = NewScreen()
		ImageLabel.ImageContent = Screen.Content
		Screen.Write(Console.GetScreenBuffer())

	Design Notes
		Roblox refreshes one changed EditableImage per display frame, so several screens share the rate.
		Published experiences need the Mesh / Image API setting turned on.
]]

const AssetService = game:GetService("AssetService")

const ScreenSize = Vector2.new(256, 240)

export type Screen = {
	-- For any image property, such as ImageLabel.ImageContent or MeshPart.TextureContent
	Content: Content,
	-- Frame: a console's screen buffer in the "Rgba" format
	Write: (Frame: buffer) -> (),
	Destroy: () -> (),
}

const function NewScreen(): Screen
	const Image = AssetService:CreateEditableImage({ Size = ScreenSize })

	const function Write(Frame: buffer)
		Image:WritePixelsBuffer(Vector2.zero, ScreenSize, Frame)
	end

	const function Destroy()
		Image:Destroy()
	end

	return {
		Content = Content.fromObject(Image),
		Write = Write,
		Destroy = Destroy,
	}
end

return NewScreen
