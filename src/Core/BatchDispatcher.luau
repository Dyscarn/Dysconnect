--!strict
--!optimize 2

const RunService = game:GetService("RunService")

const Types = require("../Types")
const Config = require("../Config")
const Transmission = require("../Net/Transmission")
const ReadyRegistry = require("../Net/ReadyRegistry")
const PacketSerializer = require("./PacketSerializer")

const IS_SERVER = RunService:IsServer()

const BatchQueue = {} :: { Types.TargetedBatchPacket }

const function AddToQueue(player: (Player | { Player } | "All")?, name: string, Type: Types.RemoteType, Args: Types.Args)
	if Config.Debug.SentPackets and (name:sub(0, 2) ~= "__" or not Config.Debug.ExcludeReserved) then
		print(`[Dysconnect (DEBUG)] Added event of type "{Type}" with name {name} to batch queue.\n{debug.traceback()}`)
	end

	if typeof(player) == "table" then
		for _, Target in player do
			table.insert(BatchQueue, {
				Target = Target,
				EventName = name,
				EventType = Type,
				Args = Args,
			})
		end

		return
	end

	table.insert(BatchQueue, {
		Target = player,
		EventName = name,
		EventType = Type,
		Args = Args,
	})
end

const function SendBatchToPlayer(Player: Player, Type: Types.RemoteType, Events: { Types.BatchPacket })
	const event = Transmission.Instances[Type] :: RemoteEvent --[[ | UnreliableRemoteEvent ]]
	if not event then
		return
	end

	const EnvelopeBuffer, InstanceList = PacketSerializer.PackBatchEnvelope(Events)
	-- Compressing it like this will add slight but negligible overhead
	-- because of an attempt to serialize InstanceList and failing,
	-- but it's not like i care enough to change it.
	-- -dys
	const Compressed = PacketSerializer.PackArgumentsForNetwork("__Batch", table.pack(EnvelopeBuffer, InstanceList))
	const Remote = event :: RemoteEvent
	Remote:FireClient(Player, Compressed)
end

const function SendBatchEntries(Player: Player, Type: Types.RemoteType, Entries: { Types.BatchPacket })
	const Current = {} :: { Types.BatchPacket }
	local CurrentSize = 0
	const MaxBytes = Config.Batching.MaxBatchSize * 1024

	for _, Entry in Entries do
		const Size = PacketSerializer.GetSizeOfBatchEvent(Entry.Args)
		if #Current > 0 and CurrentSize + Size > MaxBytes then
			SendBatchToPlayer(Player, Type, Current)
			table.clear(Current)
			CurrentSize = 0
		end

		table.insert(Current, Entry)
		CurrentSize += Size
	end

	if #Current > 0 then
		SendBatchToPlayer(Player, Type, Current)
	end
end

const function FlushBatchRun(Player: Player, BatchRun: { Types.BatchPacket }, BatchType: Types.RemoteType?)
	if #BatchRun == 0 or BatchType == nil then
		return
	end

	SendBatchEntries(Player, BatchType, BatchRun)
	table.clear(BatchRun)
end

const function FlushPending(Player: Player, Entries: { Types.PendingEvent })
	const BatchRun = {} :: { Types.BatchPacket }
	local BatchType: Types.RemoteType? = nil

	for _, Entry in Entries do
		if Entry.Batch then
			if BatchType ~= nil and BatchType ~= Entry.EventType then
				FlushBatchRun(Player, BatchRun, BatchType)
				BatchType = nil
			end

			BatchType = Entry.EventType
			table.insert(BatchRun, {
				EventName = Entry.EventName,
				Args = Entry.Args,
			})
		else
			FlushBatchRun(Player, BatchRun, BatchType)
			BatchType = nil
			Transmission.FireClientConnection(Player, Entry.EventName, Entry.EventType, table.unpack(Entry.Args), Transmission.FireOptions({ Batch = false }))
		end
	end

	FlushBatchRun(Player, BatchRun, BatchType)
end

const function AddCall(
	SelectedCalls: { [Types.RemoteType]: { [Player | "Server"]: { Types.BatchPacket } } },
	AccumulatedSizes: { [Types.RemoteType]: { [Player | "Server"]: number } },
	Type: Types.RemoteType,
	Target: Player | "Server",
	Event: Types.BatchPacket,
	Size: number
)
	const Calls = SelectedCalls[Type]
	if Calls[Target] == nil then
		Calls[Target] = {}
	end

	table.insert(Calls[Target], Event)
	AccumulatedSizes[Type][Target] = (AccumulatedSizes[Type][Target] or 0) + Size
end

const function FireQueuedCalls()
	if #BatchQueue == 0 then
		return
	end

	if not IS_SERVER and not ReadyRegistry.IsClientReady() then
		return
	end

	const SelectedCalls = {
		REMOTE_EVENT = {},
		UREMOTE_EVENT = {},
	} :: { [Types.RemoteType]: { [Player | "Server"]: { Types.BatchPacket } } }
	const AccumulatedSizes = {
		REMOTE_EVENT = {},
		UREMOTE_EVENT = {},
	} :: { [Types.RemoteType]: { [Player | "Server"]: number } }
	const IndexesToRemove = {} :: { number }

	for Index, Event in BatchQueue do
		const BufferLength = PacketSerializer.GetSizeOfBatchEvent(Event.Args)
		const EventType = Event.EventType
		const EventTarget = Event.Target or "Server"

		const Size = BufferLength / 1024
		--if the size of the call args is already bigger than the max limit, just send it immediately
		if Size >= Config.Batching.MaxBatchSize then
			--only remove it from queue if it's bigger than the cap or if it's sent
			table.insert(IndexesToRemove, Index)
			-- gotta add FireOptions here so it doesn't try to batch it again at all,
			-- which would make an infinite loop of doom and despair
			const Options = Transmission.FireOptions({ Batch = false })
			if EventTarget == "Server" then
				if not IS_SERVER then
					Transmission.FireServerConnection(Event.EventName, EventType, table.unpack(Event.Args), Options)
				end
			elseif IS_SERVER then
				if Event.Target == "All" then
					Transmission.FireAllClientConnection(Event.EventName, EventType, table.unpack(Event.Args), Options)
				else
					Transmission.FireClientConnection(EventTarget :: Player, Event.EventName, EventType, table.unpack(Event.Args), Options)
				end
			end
			continue
		end

		if IS_SERVER then
			if Event.Target == "All" then
				const ReadyPlayers = ReadyRegistry.GetReadyPlayers()
				local CanAdd = true

				for _, Player in ReadyPlayers do
					const Existing = AccumulatedSizes[EventType][Player]
					if Existing and Existing + Size > Config.Batching.MaxBatchSize then
						CanAdd = false
						break
					end
				end

				if not CanAdd then
					continue
				end

				for _, Player in ReadyPlayers do
					AddCall(SelectedCalls, AccumulatedSizes, EventType, Player, Event, Size)
				end

				if Config.Readiness.BroadcastsToUnreadyPlayers == "Queue" then
					for _, Player in ReadyRegistry.GetUnreadyPlayers() do
						ReadyRegistry.Enqueue(Player, {
							EventName = Event.EventName,
							EventType = EventType,
							Args = Event.Args,
							Batch = true,
						})
					end
				end

				table.insert(IndexesToRemove, Index)
				continue
			end

			if EventTarget == "Server" then
				table.insert(IndexesToRemove, Index)
				continue
			end

			const TargetPlayer = EventTarget :: Player
			if not ReadyRegistry.IsReady(TargetPlayer) then
				if Config.Readiness.EventsToUnreadyPlayers == "Queue" then
					ReadyRegistry.Enqueue(TargetPlayer, {
						EventName = Event.EventName,
						EventType = EventType,
						Args = Event.Args,
						Batch = true,
					})
				end

				table.insert(IndexesToRemove, Index)
				continue
			end

			const Existing = AccumulatedSizes[EventType][TargetPlayer]
			if Existing and Existing + Size > Config.Batching.MaxBatchSize then
				continue
			end

			AddCall(SelectedCalls, AccumulatedSizes, EventType, TargetPlayer, Event, Size)
			table.insert(IndexesToRemove, Index)
		else
			const Existing = AccumulatedSizes[EventType].Server
			if Existing and Existing + Size > Config.Batching.MaxBatchSize then
				continue
			end

			AddCall(SelectedCalls, AccumulatedSizes, EventType, "Server", Event, Size)
			table.insert(IndexesToRemove, Index)
		end
	end

	for index = #IndexesToRemove, 1, -1 do
		table.remove(BatchQueue, IndexesToRemove[index])
	end
	table.clear(IndexesToRemove)

	for _, Group in AccumulatedSizes do --clean this, why not?
		table.clear(Group)
	end
	table.clear(AccumulatedSizes)

	for Type, CallGroup in SelectedCalls do
		const event = Transmission.Instances[Type] :: RemoteEvent --[[ | UnreliableRemoteEvent ]]
		if not event then
			continue
		end

		for Target, Events in CallGroup do
			const EnvelopeBuffer, InstanceList = PacketSerializer.PackBatchEnvelope(Events)
			-- Compressing it like this will add slight but negligible overhead
			-- because of an attempt to serialize InstanceList and failing,
			-- but it's not like i care enough to change it.
			-- -dys
			const Compressed = PacketSerializer.PackArgumentsForNetwork("__Batch", table.pack(EnvelopeBuffer, InstanceList))

			if Target == "Server" then
				if not IS_SERVER then
					(event :: RemoteEvent):FireServer(Compressed)
				end
			elseif IS_SERVER then
				(event :: RemoteEvent):FireClient(Target :: Player, Compressed)
			end
		end
	end
end

return table.freeze({
	AddToQueue = AddToQueue,
	FireQueuedCalls = FireQueuedCalls,
	FlushPending = FlushPending,
})
