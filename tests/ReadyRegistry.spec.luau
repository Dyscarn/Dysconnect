const Harness = require("./harness")

Harness.Test("ReadyRegistry queues events until a server player is marked ready", function()
	const Loader = Harness.CreateLoader({ IsServer = true })
	const ReadyRegistry = Loader.Load("src/Net/ReadyRegistry")

	const Player1 = { Parent = {} }
	const Player2 = { Parent = {} }
	table.insert(Loader.Players, Player1)
	table.insert(Loader.Players, Player2)

	const Event1 = {
		EventName = "First",
		EventType = "REMOTE_EVENT",
		Args = { n = 0 },
		Batch = false,
	}
	const Event2 = {
		EventName = "Second",
		EventType = "REMOTE_EVENT",
		Args = table.pack(1),
		Batch = true,
	}

	Harness.Equal(ReadyRegistry.IsReady(Player1), false)
	ReadyRegistry.Enqueue(Player1, Event1)
	ReadyRegistry.Enqueue(Player1, Event2)

	Harness.Equal(ReadyRegistry.IsReady(Player1), false)
	Harness.Equal(#ReadyRegistry.GetReadyPlayers(), 0)
	Harness.Equal(#ReadyRegistry.GetUnreadyPlayers(), 2)

	const Pending = ReadyRegistry.MarkReady(Player1)
	Harness.Equal(ReadyRegistry.IsReady(Player1), true)
	Harness.Equal(#Pending, 2)
	Harness.Equal(Pending[1].EventName, "First")
	Harness.Equal(Pending[2].EventName, "Second")
	Harness.Equal(#ReadyRegistry.MarkReady(Player1), 0)
	Harness.Equal(#ReadyRegistry.GetReadyPlayers(), 1)
	Harness.Equal(#ReadyRegistry.GetUnreadyPlayers(), 1)

	ReadyRegistry.Remove(Player1)
	Harness.Equal(ReadyRegistry.IsReady(Player1), false)
	Harness.Equal(#ReadyRegistry.MarkReady(Player1), 0)
	ReadyRegistry.Enqueue(Player1, Event1)
	Harness.Equal(#ReadyRegistry.MarkReady(Player1), 0)
end)

Harness.Test("ReadyRegistry tracks client readiness and attributes", function()
	const Loader = Harness.CreateLoader({ IsServer = false })
	const ReadyRegistry = Loader.Load("src/Net/ReadyRegistry")

	Harness.Equal(ReadyRegistry.IsClientReady(), false)
	Harness.Equal(Loader.Attributes.ClientReady, nil)

	ReadyRegistry.SetClientReady()
	Harness.Equal(ReadyRegistry.IsClientReady(), true)
	Harness.Equal(Loader.Attributes.ClientReady, true)

	ReadyRegistry.Clear()
	Harness.Equal(ReadyRegistry.IsClientReady(), false)
	Harness.Equal(Loader.Attributes.ClientReady, nil)
end)

return nil
