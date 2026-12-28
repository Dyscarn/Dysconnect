const fs = require("@lute/fs")
const luau = require("@lute/luau")

const Harness = {}

const Tests: { { Name: string, Callback: () -> () } } = {}

function Harness.Test(Name: string, Callback: () -> ())
	table.insert(Tests, {
		Name = Name,
		Callback = Callback,
	})
end

const function NormalizePath(Path: string): string
	const Parts = {}

	for Part in string.gmatch(Path, "[^/]+") do
		if Part == ".." then
			table.remove(Parts)
		elseif Part ~= "." and Part ~= "" then
			table.insert(Parts, Part)
		end
	end

	return table.concat(Parts, "/")
end

const function FileExists(Path: string): boolean
	const Success, Info = pcall(fs.stat, Path)
	return Success and Info.type == "file"
end

const function ResolveModulePath(Path: string): string
	if FileExists(Path) then
		return Path
	end

	const WithExtension = Path .. ".luau"
	if FileExists(WithExtension) then
		return WithExtension
	end

	const WithInit = Path .. "/init.luau"
	if FileExists(WithInit) then
		return WithInit
	end

	return WithExtension
end

const function Dirname(Path: string): string
	return string.match(Path, "^(.*)/[^/]+$") or "."
end

function Harness.CreateLoader(Options: { [string]: any }?)
	Options = Options or {}

	const Attributes: { [string]: any } = {}
	const Warnings: { { any } } = {}
	const Players: { any } = Options.Players or Options.players or {}
	const IsServer: boolean = if Options.IsServer ~= nil then Options.IsServer else true

	const Entrypoint = {
		SetAttribute = function(_self: any, Name: string, Value: any)
			Attributes[Name] = Value
		end,
		GetAttribute = function(_self: any, Name: string)
			return Attributes[Name]
		end,
	}
	const ScriptMock = {
		Parent = {
			Parent = Entrypoint,
		},
	}

	const HttpService = {
		JSONEncode = function(_self: any, Value: any)
			error("JSONService stub was called for " .. tostring(Value))
		end,
		JSONDecode = function(_self: any, Value: string)
			error("JSONService stub was called for " .. Value)
		end,
	}
	const RunService = {
		IsServer = function(_self: any)
			return IsServer
		end,
	}
	const PlayersService = {
		GetPlayers = function(_self: any)
			return Players
		end,
	}

	const Mocks: { [string]: any } = {
		game = {
			GetService = function(_self: any, Name: string)
				if Name == "HttpService" then
					return HttpService
				elseif Name == "RunService" then
					return RunService
				elseif Name == "Players" then
					return PlayersService
				end

				error("Unexpected service: " .. Name)
			end,
		},
		Enum = {
			EasingStyle = {
				GetEnumItems = function()
					return {}
				end,
				Linear = 0,
			},
			EasingDirection = {
				GetEnumItems = function()
					return {}
				end,
				Out = 0,
			},
		},
		script = ScriptMock,
		warn = function(...: any)
			table.insert(Warnings, table.pack(...))
		end,
		task = {
			wait = function() end,
			spawn = function(Callback: (...any) -> (), ...: any)
				Callback(...)
			end,
		},
	}

	for Name, Value in Options.Mocks or {} do
		Mocks[Name] = Value
	end

	const Cache: { [string]: any } = {}
	const NativeRequire = require

	const function LoadModule(Path: string): any
		const Resolved = ResolveModulePath(NormalizePath(Path))

		if Cache[Resolved] ~= nil then
			return Cache[Resolved]
		end

		const Handle = fs.open(Resolved, "r")
		if not Handle then
			error(`Could not open module: {Resolved}`)
		end
		const Source = fs.read(Handle, math.huge)
		fs.close(Handle)
		const Compiled = luau.compile(Source, Resolved)
		-- selene: allow(global_usage)
		const Environment: { [string]: any } = table.clone(_G)

		for Name, Value in Mocks do
			Environment[Name] = Value
		end

		Environment.require = function(Request: string): any
			if string.sub(Request, 1, 6) == "@self/" then
				return LoadModule(Dirname(Resolved) .. "/" .. string.sub(Request, 7))
			elseif string.sub(Request, 1, 1) == "." then
				return LoadModule(Dirname(Resolved) .. "/" .. Request)
			elseif string.sub(Request, 1, 6) == "@lute/" then
				return NativeRequire(Request)
			end

			return NativeRequire(Request)
		end

		const Chunk = luau.load(Compiled, Resolved, Environment)
		const Result = Chunk()
		Cache[Resolved] = Result
		return Result
	end

	return {
		Load = LoadModule,
		Attributes = Attributes,
		Warnings = Warnings,
		Players = Players,
		Entrypoint = Entrypoint,
		Mocks = Mocks,
	}
end

function Harness.Equal(Actual: any, Expected: any, Message: string?)
	if Actual ~= Expected then
		error((if Message then Message .. ": " else "") .. `expected {tostring(Expected)}, got {tostring(Actual)}`, 2)
	end
end

function Harness.DeepEqual(Actual: any, Expected: any, Path: string?)
	Path = Path or "value"

	if typeof(Actual) == "buffer" and typeof(Expected) == "buffer" then
		Harness.Equal(buffer.len(Actual), buffer.len(Expected), Path .. " length")
		for Index = 0, buffer.len(Actual) - 1 do
			Harness.Equal(buffer.readu8(Actual, Index), buffer.readu8(Expected, Index), Path .. " byte " .. Index)
		end
		return
	end

	if typeof(Actual) ~= typeof(Expected) then
		error(`{Path}: expected type {typeof(Expected)}, got {typeof(Actual)}`, 2)
	end

	if typeof(Actual) ~= "table" then
		if typeof(Actual) == "number" and math.abs(Actual - Expected) <= 1e-4 then
			return
		end
		Harness.Equal(Actual, Expected, Path)
		return
	end

	for Key, Value in Actual do
		Harness.DeepEqual(Value, Expected[Key], `{Path}.{tostring(Key)}`)
	end

	for Key, Value in Expected do
		if Actual[Key] == nil then
			error(`{Path}.{tostring(Key)}: missing value {tostring(Value)}`, 2)
		end
	end
end

function Harness.Throws(Callback: () -> (), Message: string?)
	const Succeeded = pcall(Callback)
	if Succeeded then
		error(if Message then Message .. ": expected an error" else "expected an error", 2)
	end
end

function Harness.Run(): ()
	local Passed = 0
	local Failed = 0

	for _, Test in Tests do
		const Success, Error = xpcall(Test.Callback, debug.traceback)
		if Success then
			Passed += 1
			print(`[PASS] {Test.Name}`)
		else
			Failed += 1
			print(`[FAIL] {Test.Name}\n{Error}`)
		end
	end

	print(`\n{Passed} passed, {Failed} failed, {Passed + Failed} total`)

	if Failed > 0 then
		error(`{Failed} test(s) failed`, 0)
	end
end

return Harness
