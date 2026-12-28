const Harness = require("./harness")

Harness.Test("IdentifierAllocator starts at 4 and reuses the lowest freed ID", function()
	const Loader = Harness.CreateLoader()
	const Allocator = Loader.Load("src/Net/IdentifierAllocator")

	const Four = Allocator.Register("Fourth")
	const Five = Allocator.Register("Fifth")
	const Six = Allocator.Register("Sixth")

	Harness.Equal(Four, 4)
	Harness.Equal(Five, 5)
	Harness.Equal(Six, 6)
	Harness.Throws(function()
		Allocator.Register("Fourth")
	end, "duplicate name")
	Harness.Equal(Allocator.GetObjectByID(4), "Fourth")
	Harness.Equal(Allocator.GetIDByObject("Fourth"), 4)

	Allocator.Unregister(Five)
	Allocator.Unregister(Four)
	Harness.Equal(Allocator.Register("ReusedFirst"), 4)
	Harness.Equal(Allocator.Register("ReusedSecond"), 5)
end)

return nil
