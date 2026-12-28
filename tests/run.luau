const Harness = require("./harness")

require("./PacketSerializer.spec")
require("./BinaryCodec.spec")
require("./ReadyRegistry.spec")
require("./IdentifierAllocator.spec")

Harness.Run()
