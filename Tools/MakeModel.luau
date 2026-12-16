--!optimize 2

--[[
	Builds the files that Roblox Studio opens, in Build:
		Nes.rbxmx      the library (Source) as a folder named Nes, to insert into ReplicatedStorage
		Example.rbxmx  the example (Example) as an Actor named Example, to insert beside it
		Example.rbxlx  a place holding both

	Files map to instances as in Studio's script sync: a folder with an init.luau is that ModuleScript with the
	other files as its children, .client.luau is a Script with the client run context, .luau a ModuleScript.

	Usage: lute run Tools/MakeModel.luau
]]

const Fs = require("@lute/fs")

const OutputPath = "Build"
const ClientRunContext = 2
-- Studio refuses a longer source
const MaxSourceLength = 199999

const function ReadFile(Path: string): string
	const Handle = Fs.open(Path, "r")
	const Contents = Fs.read(Handle)
	Fs.close(Handle)

	if #Contents > MaxSourceLength then
		error(`{Path} has {#Contents} characters; a Roblox script holds at most {MaxSourceLength}`)
	end

	return Contents
end

const function WriteFile(Path: string, Contents: string)
	const Handle = Fs.open(Path, "w")
	Fs.write(Handle, Contents)
	Fs.close(Handle)
	print(`{Path}: {#Contents // 1024} KB`)
end

const function ScriptItem(ClassName: string, Name: string, Path: string, Children: string): string
	const Source = string.gsub(ReadFile(Path), "]]>", "]]]]><![CDATA[>")
	const RunContext = if ClassName == "Script" then `<token name="RunContext">{ClientRunContext}</token>` else ""

	return `<Item class="{ClassName}"><Properties><string name="Name">{Name}</string>{RunContext}<ProtectedString name="Source"><![CDATA[{Source}]]></ProtectedString></Properties>{Children}</Item>\n`
end

const function FolderItem(Name: string, Path: string, ClassName: string?): string
	const Names: { string } = {}
	local HasInit = false

	for _, Entry in Fs.listdir(Path) do
		if Entry.name == "init.luau" then
			HasInit = true
		else
			table.insert(Names, Entry.name)
		end
	end
	table.sort(Names)

	const Children: { string } = {}
	for _, FileName in Names do
		const ChildPath = `{Path}/{FileName}`

		if Fs.type(ChildPath) == "dir" then
			table.insert(Children, FolderItem(FileName, ChildPath))
		elseif const ClientName = string.match(FileName, "^(.+)%.client%.luau$") then
			table.insert(Children, ScriptItem("Script", ClientName, ChildPath, ""))
		elseif const ModuleName = string.match(FileName, "^(.+)%.luau$") then
			table.insert(Children, ScriptItem("ModuleScript", ModuleName, ChildPath, ""))
		end
	end

	if HasInit then
		return ScriptItem("ModuleScript", Name, `{Path}/init.luau`, table.concat(Children))
	end
	return `<Item class="{ClassName or "Folder"}"><Properties><string name="Name">{Name}</string></Properties>{table.concat(Children)}</Item>\n`
end

const function Document(Items: string): string
	return `<roblox version="4">\n{Items}</roblox>\n`
end

const Library = FolderItem("Nes", "Source")
-- An Actor, so that the player runs its frames in a parallel phase
const Example = FolderItem("Example", "Example", "Actor")

if not Fs.exists(OutputPath) then
	Fs.mkdir(OutputPath)
end

WriteFile(`{OutputPath}/Nes.rbxmx`, Document(Library))
WriteFile(`{OutputPath}/Example.rbxmx`, Document(Example))
WriteFile(`{OutputPath}/Example.rbxlx`, Document(`<Item class="ReplicatedStorage"><Properties><string name="Name">ReplicatedStorage</string></Properties>{Library}{Example}</Item>\n`))
