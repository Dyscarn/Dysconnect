const Harness = require("./harness")

local Loader
local PacketSerializer
local IdentifierRegistry

local function Setup()
	if not PacketSerializer then
		Loader = Harness.CreateLoader()
		PacketSerializer = Loader.Load("src/Core/PacketSerializer")
		IdentifierRegistry = Loader.Load("src/Core/IdentifierRegistry")
	end
end

Harness.Test("PacketSerializer keeps the event name for zero-argument events", function()
	Setup()
	const ID = IdentifierRegistry.GenerateIdForName("TestZeroArg")
	const Packed = PacketSerializer.PackArgumentsForNetwork("TestZeroArg", { n = 0 })

	Harness.Equal(typeof(Packed[1]), "number")
	Harness.Equal(Packed[1], ID)

	const Name, Args, ArgCount, InstanceCount = PacketSerializer.UnpackArgumentsFromNetwork(Packed)

	Harness.Equal(Name, "TestZeroArg")
	Harness.Equal(ArgCount, 0)
	Harness.Equal(Args.n, 0)
	Harness.Equal(InstanceCount, 0)
	Harness.Equal(select("#", PacketSerializer.UnpackArgTable(Args)), 0)
end)

Harness.Test("PacketSerializer round-trips a single argument", function()
	Setup()
	IdentifierRegistry.GenerateIdForName("TestSingleArg")

	const Packed = PacketSerializer.PackArgumentsForNetwork("TestSingleArg", table.pack("hello"))
	const Name, Args, ArgCount = PacketSerializer.UnpackArgumentsFromNetwork(Packed)
	const Values = table.pack(PacketSerializer.UnpackArgTable(Args))

	Harness.Equal(Name, "TestSingleArg")
	Harness.Equal(ArgCount, 1)
	Harness.Equal(Values.n, 1)
	Harness.DeepEqual(Values[1], "hello")
end)

Harness.Test("PacketSerializer round-trips multiple mixed arguments", function()
	Setup()
	IdentifierRegistry.GenerateIdForName("TestMultiArg")

	const Buffer = buffer.create(3)
	buffer.writeu8(Buffer, 0, 1)
	buffer.writeu8(Buffer, 1, 2)
	buffer.writeu8(Buffer, 2, 3)

	const Expected = table.pack(42, -7, "hello", true, { 1, 2, 3 }, { a = "b", c = 5 }, Buffer)
	const Packed = PacketSerializer.PackArgumentsForNetwork("TestMultiArg", Expected)
	const Name, Args, ArgCount, InstanceCount = PacketSerializer.UnpackArgumentsFromNetwork(Packed)
	const Values = table.pack(PacketSerializer.UnpackArgTable(Args))

	Harness.Equal(Name, "TestMultiArg")
	Harness.Equal(ArgCount, Expected.n)
	Harness.Equal(InstanceCount, 0)
	Harness.Equal(Values.n, Expected.n)

	for Index = 1, Expected.n do
		Harness.DeepEqual(Values[Index], Expected[Index], `argument {Index}`)
	end
end)

Harness.Test("PacketSerializer round-trips batch envelopes including zero-argument entries", function()
	Setup()
	IdentifierRegistry.GenerateIdForName("TestBatchZero")
	IdentifierRegistry.GenerateIdForName("TestBatchArgs")

	const Entries = {
		{
			EventName = "TestBatchZero",
			Args = { n = 0 },
		},
		{
			EventName = "TestBatchArgs",
			Args = table.pack("hello", 123, true, { a = 1 }),
		},
	}

	const Envelope, InstanceList = PacketSerializer.PackBatchEnvelope(Entries)
	const Decoded = PacketSerializer.UnpackBatchEnvelope(Envelope, InstanceList)

	Harness.Equal(#Decoded, 2)
	Harness.Equal(Decoded[1].EventName, "TestBatchZero")
	Harness.Equal(Decoded[1].Args.n, 0)
	Harness.Equal(Decoded[2].EventName, "TestBatchArgs")

	const Values = table.pack(PacketSerializer.UnpackArgTable(Decoded[2].Args))
	Harness.Equal(Values.n, 4)
	Harness.DeepEqual(Values[1], "hello")
	Harness.DeepEqual(Values[2], 123)
	Harness.DeepEqual(Values[3], true)
	Harness.DeepEqual(Values[4], { a = 1 })
end)

Harness.Test("PacketSerializer extracts FireOptions without mutating the original arguments", function()
	Setup()
	const Original = table.pack(1, "two", { __DysconnectFireOptions = true, Batch = false })
	const ShouldBatch, Clean = PacketSerializer.ExtractFireOptions(Original)

	Harness.Equal(ShouldBatch, false)
	Harness.Equal(Original.n, 3)
	Harness.Equal(Clean.n, 2)
	Harness.Equal(Clean[1], 1)
	Harness.Equal(Clean[2], "two")
end)

return nil
