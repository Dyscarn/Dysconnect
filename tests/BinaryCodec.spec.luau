const Harness = require("./harness")

local BinaryCodec

local function GetBinaryCodec()
	if not BinaryCodec then
		const Loader = Harness.CreateLoader()
		BinaryCodec = Loader.Load("src/Net/BinaryCodec")
	end

	return BinaryCodec
end

local function RoundTrip(Value: any): (any, number, number)
	GetBinaryCodec()
	const Tag = BinaryCodec.GetTagFromValue(Value)
	const PayloadSize = BinaryCodec.GetPayloadSize(Tag, Value)
	const Buffer = buffer.create(1 + PayloadSize)

	buffer.writeu8(Buffer, 0, Tag)
	const EndOffset = BinaryCodec.GetWriter(Tag)(Buffer, 1, Value, {})

	Harness.Equal(EndOffset, 1 + PayloadSize, "writer offset matches payload size")
	Harness.Equal(EndOffset, buffer.len(Buffer), "writer filled the exact buffer size")

	const Decoded, ReadOffset = BinaryCodec.GetReader(Tag)(Buffer, 1, {})
	Harness.Equal(ReadOffset, EndOffset, "reader offset matches writer offset")

	return Decoded, Tag, 1 + PayloadSize
end

Harness.Test("BinaryCodec round-trips primitives and picks compact numeric tags", function()
	GetBinaryCodec()
	const Cases: { { Value: any, Tag: number } } = {
		{ Value = nil, Tag = BinaryCodec.Enum.NIL },
		{ Value = true, Tag = BinaryCodec.Enum.True },
		{ Value = false, Tag = BinaryCodec.Enum.False },
		{ Value = 0, Tag = BinaryCodec.Enum.UInt8 },
		{ Value = 255, Tag = BinaryCodec.Enum.UInt8 },
		{ Value = 256, Tag = BinaryCodec.Enum.UInt16 },
		{ Value = 65_535, Tag = BinaryCodec.Enum.UInt16 },
		{ Value = 65_536, Tag = BinaryCodec.Enum.UInt32 },
		{ Value = 4_294_967_295, Tag = BinaryCodec.Enum.UInt32 },
		{ Value = -1, Tag = BinaryCodec.Enum.Int8 },
		{ Value = -128, Tag = BinaryCodec.Enum.Int8 },
		{ Value = -129, Tag = BinaryCodec.Enum.Int16 },
		{ Value = -32_768, Tag = BinaryCodec.Enum.Int16 },
		{ Value = -32_769, Tag = BinaryCodec.Enum.Int32 },
		{ Value = -2_147_483_648, Tag = BinaryCodec.Enum.Int32 },
	}

	for _, Case in Cases do
		const Decoded, Tag = RoundTrip(Case.Value)
		Harness.Equal(Tag, Case.Tag, `tag for {tostring(Case.Value)}`)
		Harness.DeepEqual(Decoded, Case.Value, `decoded {tostring(Case.Value)}`)
	end
end)

Harness.Test("BinaryCodec round-trips strings across every length boundary", function()
	GetBinaryCodec()
	const Cases: { { Length: number, Tag: number } } = {
		{ Length = 0, Tag = BinaryCodec.Enum.string },
		{ Length = 1, Tag = BinaryCodec.Enum.string },
		{ Length = 255, Tag = BinaryCodec.Enum.string },
		{ Length = 256, Tag = BinaryCodec.Enum.LongString },
		{ Length = 65_535, Tag = BinaryCodec.Enum.LongString },
		{ Length = 65_536, Tag = BinaryCodec.Enum.LongerString },
	}

	for _, Case in Cases do
		const Value = string.rep("a", Case.Length)
		const Decoded, Tag = RoundTrip(Value)
		Harness.Equal(Tag, Case.Tag, `tag for string length {Case.Length}`)
		Harness.DeepEqual(Decoded, Value, `decoded string length {Case.Length}`)
	end
end)

Harness.Test("BinaryCodec packs empty tables into a single tag byte", function()
	const Decoded, Tag, Size = RoundTrip({})

	Harness.Equal(Tag, BinaryCodec.Enum.EmptyTable)
	Harness.Equal(Size, 1)
	Harness.DeepEqual(Decoded, {})
end)

Harness.Test("BinaryCodec uses compact counts and shared tags for arrays", function()
	const Small = table.create(127, true)
	const DecodedSmall, SmallTag, SmallSize = RoundTrip(Small)
	Harness.Equal(SmallTag, BinaryCodec.Enum.Array)
	Harness.Equal(SmallSize, 4) -- tag + flags + 1-byte count + shared item tag
	Harness.DeepEqual(DecodedSmall, Small)

	const Boundary = table.create(128, true)
	local DecodedBoundary, _, BoundarySize = RoundTrip(Boundary)
	Harness.Equal(BoundarySize, 5) -- count grew to 2 bytes
	Harness.DeepEqual(DecodedBoundary, Boundary)

	const TwoByteCount = table.create(300, 0)
	local DecodedTwoByte, _, TwoByteSize = RoundTrip(TwoByteCount)
	Harness.Equal(TwoByteSize, 305) -- tag + flags + 2-byte count + shared tag + 300 bytes
	Harness.DeepEqual(DecodedTwoByte, TwoByteCount)
end)

Harness.Test("BinaryCodec round-trips mixed and nested tables", function()
	const Value = {
		homogeneous = { 1, 2, 3, 4, 5 },
		mixed = { 1, "two", true, {}, { nested = "yes" } },
		map = { a = 1, b = 2, c = 3 },
		deep = { level1 = { level2 = { level3 = { "ok", 7 } } } },
	}

	const Decoded = RoundTrip(Value)
	Harness.DeepEqual(Decoded, Value)
end)

Harness.Test("BinaryCodec uses shared tags for homogeneous maps", function()
	const Value = { a = 1, b = 2, c = 3 }
	const Decoded, Tag, Size = RoundTrip(Value)

	Harness.Equal(Tag, BinaryCodec.Enum.Map)
	Harness.Equal(Size, 14) -- tag + flags + count + key tag + value tag + 3 keys + 3 values
	Harness.DeepEqual(Decoded, Value)
end)

Harness.Test("BinaryCodec rejects malformed buffers and unknown tags", function()
	GetBinaryCodec()
	const Buffer = buffer.create(5)
	buffer.writeu8(Buffer, 0, BinaryCodec.Enum.buffer)
	buffer.writeu32(Buffer, 1, 100)

	Harness.Throws(function()
		BinaryCodec.GetReader(BinaryCodec.Enum.buffer)(Buffer, 1, {})
	end, "malformed buffer length")

	const BadCount = buffer.create(5)
	buffer.writeu8(BadCount, 0, BinaryCodec.Enum.Array)
	buffer.writeu8(BadCount, 1, 0)
	buffer.writeu8(BadCount, 2, 0xFF)
	buffer.writeu8(BadCount, 3, 0xFF)
	buffer.writeu8(BadCount, 4, 0xFF)

	Harness.Throws(function()
		BinaryCodec.GetReader(BinaryCodec.Enum.Array)(BadCount, 1, {}, nil)
	end, "malformed table count")

	Harness.Throws(function()
		BinaryCodec.GetWriter(200)
	end, "unknown writer tag")
	Harness.Throws(function()
		BinaryCodec.GetReader(200)
	end, "unknown reader tag")
end)

Harness.Test("BinaryCodec rejects arrays over the 65535 element cap", function()
	GetBinaryCodec()
	const Huge = table.create(65_536, 0)
	Harness.Throws(function()
		BinaryCodec.GetWriter(BinaryCodec.Enum.Array)(buffer.create(1), 1, Huge, {})
	end, "array over cap")
end)

return nil
