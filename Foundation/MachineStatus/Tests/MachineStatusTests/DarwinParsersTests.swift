//
//  DarwinParsersTests.swift
//  MachineStatusTests
//

@testable import MachineStatus
import Testing

@Suite
struct DarwinParsersTests {
    @Test
    func processTimesAndCPUPercentAcrossCapacity() {
        let listing = """
            1 Ss    20:20.13  79:18.20
          345 R    1:03:47.84 2-01:55:54.50
          348 S       0:54.69   1:57.69
          bad line
        """
        let parsed = ProcParsers.parseDarwinProcessTimes(listing)
        #expect(parsed.times.count == 3 && parsed.running == 1)
        #expect(abs((parsed.times[1]?.total ?? 0) - 4758.2) < 0.001)
        #expect(abs((parsed.times[345]?.user ?? 0) - 3827.84) < 0.001)
        #expect(abs((parsed.times[345]?.total ?? 0) - 179_754.5) < 0.001)

        let before: [Int: ProcParsers.DarwinCPUTime] = [
            1: .init(user: 10, total: 20),
            2: .init(user: 5, total: 5),
            3: .init(user: 100, total: 100),
        ]
        let after: [Int: ProcParsers.DarwinCPUTime] = [
            1: .init(user: 12, total: 23),
            2: .init(user: 6, total: 6),
            4: .init(user: 1, total: 2),
        ]
        let percent = ProcParsers.darwinCPUPercent(before: before, after: after, interval: 3, cpuCount: 2)
        #expect(abs(percent.sumUsed - 100) < 0.001)
        #expect(abs(percent.sumUser - 66.667) < 0.001)
        #expect(abs(percent.sumSystem - 33.333) < 0.001)
        #expect(ProcParsers.darwinCPUPercent(before: after, after: after, interval: 3, cpuCount: 2).sumUsed == 0)
    }

    @Test
    func darwinLoadavgMemoryNetstatAndSystemInfo() {
        let load = ProcParsers.parseDarwinLoadavg("{ 10.83 6.62 6.06 }\n")
        #expect(abs((load?.load1 ?? 0) - 10.83) < 0.001 && abs((load?.load15 ?? 0) - 6.06) < 0.001)
        #expect(ProcParsers.parseDarwinLoadavg("garbage") == nil)

        let memory = ServerStatus.MemoryInfo(darwinMemory: """
        hw.memsize: 17179869184
        hw.pagesize: 16384
        vm.swapusage: total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                                     4497.
        Pages speculative:                              1547.
        Pages occupied by compressor:                  21904.
        File-backed pages:                            407513.
        Anonymous pages:                              486560.
        """)
        #expect(memory.memTotal == 16_777_216 && memory.memFree == 96704 && memory.memCached == 6_495_456 && memory.memBuffers == 0)
        #expect(memory.swapTotal == 2_097_152 && memory.swapFree == 1_572_864 && abs(memory.swapUsed - 0.25) < 0.001)
        #expect(memory.phyUsed > 0 && memory.phyUsed < 1)

        let fallback = ServerStatus.MemoryInfo(darwinMemory: """
        hw.memsize: 8589934592
        Mach Virtual Memory Statistics: (page size of 4096 bytes)
        Pages free: 1000.
        Pages speculative: 500.
        File-backed pages: 2000.
        """)
        #expect(fallback.memFree == 6000 && fallback.memCached == 6000)

        let before = """
        Name       Mtu   Network       Address            Ipkts Ierrs     Ibytes    Opkts Oerrs     Obytes  Coll
        lo0        16384 <Link#1>                          10     0       100       10     0       100     0
        en0        1500  <Link#11>   be:c4:9b:88:a5:08    20     0      1000       30     0      2000     0
        gif0*      1280  <Link#2>                             0     0         0        0     0         0     0
        en0        1500  192.168.31    192.168.31.241      20     -      1000       30     -      2000     -
        """
        let after = """
        lo0        16384 <Link#1>                          15     0       150       20     0       250     0
        en0        1500  <Link#11>   be:c4:9b:88:a5:08    25     0      3000       40     0      6000     0
        gif0       1280  <Link#2>                             1     0        64        2     0       128     0
        """
        let network = ServerStatus.NetworkInfo(before: ProcParsers.parseDarwinNetstat(before), after: ProcParsers.parseDarwinNetstat(after), interval: 1)
        #expect(network.elements.count == 3)
        #expect(network.elements.first { $0.device == "en0" }?.rxBytesPerSec == 2000)
        #expect(network.elements.first { $0.device == "en0" }?.txBytesPerSec == 4000)
        #expect(network.elements.first { $0.device == "lo0" }?.rxBytesPerSec == 50)
        #expect(network.elements.first { $0.device == "gif0" }?.txBytesPerSec == 128)

        #expect(ProcParsers.parseDarwinUptime("1000\n{ sec = 750, usec = 912078 } Sat Oct 17 21:39:26 2026\n") == 250)
        #expect(ProcParsers.parseDarwinUptime("garbage") == 0)
        #expect(ProcParsers.parseDarwinReleaseName("ProductName:            macOS\nProductVersion:         27.2\nBuildVersion:           26B5112a") == "macOS 27.2")
    }

    @Test(arguments: [
        "/bin/ps -A -o pid=,state=,utime=,time=",
        "vm.loadavg",
        "hw.logicalcpu",
        "/usr/sbin/netstat -ibn",
        "/usr/bin/vm_stat",
        "vm.swapusage",
        "/usr/bin/sw_vers",
        "kern.boottime",
        "/bin/cat /proc/meminfo",
    ])
    func monitorScriptContainsDarwinProbesAndLinuxFallbacks(probe: String) {
        #expect(ServerStatus.monitorScript(includeStatic: true).contains(probe))
    }
}
