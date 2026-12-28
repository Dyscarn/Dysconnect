--!strict
--!optimize 2

const RunService = game:GetService("RunService")
const Players = game:GetService("Players")

const Types = require("../Types")

const IS_SERVER = RunService:IsServer()
const Entrypoint = script.Parent.Parent

local ClientIsReady = false

const ReadyPlayers: { [Player]: boolean } = {}
const PendingEvents: { [Player]: { Types.PendingEvent } } = {}
const DepartedPlayers: { [Player]: boolean } = setmetatable({}, { __mode = "k" }) :: any

--[=[
	@class ReadyRegistry
	@private
]=]
const ReadyRegistry = {}

function ReadyRegistry.IsReady(Player: Player?): boolean
	if not Player or not IS_SERVER then
		return false
	end

	return ReadyPlayers[Player] == true
end

function ReadyRegistry.MarkReady(Player: Player): { Types.PendingEvent }
	if not IS_SERVER or DepartedPlayers[Player] then
		return {}
	end

	ReadyPlayers[Player] = true

	const Pending = PendingEvents[Player] or {}
	PendingEvents[Player] = nil

	return Pending
end

function ReadyRegistry.Enqueue(Player: Player, Event: Types.PendingEvent)
	if not IS_SERVER or DepartedPlayers[Player] then
		return
	end

	const Pending = PendingEvents[Player]
	if Pending then
		table.insert(Pending, Event)
	else
		PendingEvents[Player] = { Event }
	end
end

function ReadyRegistry.WaitUntilReady(Player: Player): boolean
	if not IS_SERVER then
		return false
	end

	while not ReadyPlayers[Player] do
		if DepartedPlayers[Player] or Player.Parent == nil then
			return false
		end

		task.wait()
	end

	return true
end

function ReadyRegistry.GetReadyPlayers(): { Player }
	const List: { Player } = {}
	if not IS_SERVER then
		return List
	end

	for Player in ReadyPlayers do
		table.insert(List, Player)
	end

	return List
end

function ReadyRegistry.GetUnreadyPlayers(): { Player }
	const List: { Player } = {}
	if not IS_SERVER then
		return List
	end

	for _, Player in Players:GetPlayers() do
		if not ReadyPlayers[Player] then
			table.insert(List, Player)
		end
	end

	return List
end

function ReadyRegistry.Remove(Player: Player)
	DepartedPlayers[Player] = true
	ReadyPlayers[Player] = nil
	PendingEvents[Player] = nil
end

function ReadyRegistry.SetClientReady()
	if IS_SERVER then
		return
	end

	ClientIsReady = true
	Entrypoint:SetAttribute("ClientReady", true)
end

function ReadyRegistry.IsClientReady(): boolean
	return not IS_SERVER and ClientIsReady
end

function ReadyRegistry.WaitUntilClientReady()
	if IS_SERVER then
		return
	end

	while not ClientIsReady do
		task.wait()
	end
end

function ReadyRegistry.Clear()
	table.clear(ReadyPlayers)
	table.clear(PendingEvents)
	table.clear(DepartedPlayers)
	ClientIsReady = false
	Entrypoint:SetAttribute("ClientReady", nil)
end

return table.freeze(ReadyRegistry)
