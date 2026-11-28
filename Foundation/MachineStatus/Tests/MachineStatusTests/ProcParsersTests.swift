//
//  ProcParsersTests.swift
//  MachineStatusTests
//
//  Fixture-driven tests for the Linux /proc and os-release parsers.
//

import Foundation
@testable import MachineStatus
import Testing

@Suite
struct ProcParsersTests {
    // MARK: - /proc/meminfo & GPU

    private let meminfoFixture = """
    MemTotal:       16384000 kB
    MemFree:         1024000 kB
    MemAvailable:    8192000 kB
    Buffers:          512000 kB
    Cached:          4096000 kB
    SwapCached:            0 kB
    SwapTotal:       2097152 kB
    SwapFree:        1048576 kB
    HugePages_Total:       0
    Hugepagesize:       2048 kB
    """

    @Test
    func meminfoAndSwapCalculations() {
        let info = ProcParsers.parseMeminfo(meminfoFixture)
        #expect(info["MEMTOTAL"] == 16_384_000)
        #expect(info["MEMFREE"] == 1_024_000)
        #expect(info["BUFFERS"] == 512_000)
        #expect(info["CACHED"] == 4_096_000)
        #expect(info["SWAPTOTAL"] == 2_097_152)
        #expect(info["SWAPFREE"] == 1_048_576)
        #expect(info["HUGEPAGESIZE"] == 2048)
        #expect(info["HUGEPAGES_TOTAL"] == nil)

        let memory = ServerStatus.MemoryInfo(meminfo: meminfoFixture)
        #expect(memory.memAvailable == 8_192_000)
        #expect(abs(memory.phyUsed - 0.5) < 0.001)

        let swap = ServerStatus.MemoryInfo(
            total: 16_384_000, free: 1_024_000, buffers: 512_000, cached: 4_096_000,
            swapTotal: 2_097_152, swapFree: 1_048_576
        )
        #expect(abs(swap.swapUsed - 0.5) < 0.001)
        let expectedPhy = (16_384_000.0 - 1_024_000 - 4_096_000 - 512_000) / 16_384_000
        #expect(abs(Double(swap.phyUsed) - expectedPhy) < 0.001)

        let zeroSwap = ServerStatus.MemoryInfo(
            total: 16_384_000, free: 1_024_000, buffers: 0, cached: 0,
            swapTotal: 0, swapFree: 0
        )
        #expect(zeroSwap.swapUsed == 0 && !zeroSwap.swapUsed.isNaN)
    }

    @Test
    func nvidiaSmiCSVParser() throws {
        let csv = """
        550.54.14, GPU-1234-5678, NVIDIA GeForce RTX 4090, 24564, 4096, 20468, 95.02.3C.00.01, 35, 72, 18
        550.54.14, GPU-8765-4321, NVIDIA GeForce RTX 4090, 24564, 1024, 23540, 95.02.3C.00.01, [N/A], 10, 4
        """
        let graphics = try #require(ServerStatus.GraphicsInfo.parseCSV(csv))
        #expect(graphics.version == "550.54.14" && graphics.units.count == 2)
        #expect(graphics.units.first?.uuid == "GPU-1234-5678")
        #expect(graphics.units.first?.name == "NVIDIA GeForce RTX 4090")
        #expect(graphics.units.first?.memory.total == 24564 && graphics.units.first?.memory.used == 4096)
        #expect(graphics.units.first?.fan_speed == "35 %")
        #expect(graphics.units.first?.utilization.gpu_util == 72)
        #expect(graphics.units.last?.fan_speed == "[N/A]")
        #expect(ServerStatus.GraphicsInfo.parseCSV(ServerStatus.noGraphicsMarker) == nil)
    }

    // MARK: - /proc/stat

    private let procStatFixture = """
    cpu  100 0 200 1600 50 0 10 0 0 0
    cpu0 50 0 100 800 25 0 5 0 0 0
    cpu1 50 0 100 800 25 0 5 0 0 0
    intr 123456
    """

    @Test
    func procStatSummaryCoresAndDeltaEdgeCases() throws {
        let (summary, cores) = ProcParsers.parseProcStat(procStatFixture)
        let priv = try #require(summary)
        #expect(priv.user == 100 && priv.idle == 1600)
        #expect(cores["cpu0"]?.system == 100 && cores["cpu1"]?.iowait == 25 && cores.count == 2)

        let curr = try #require(ProcParsers.parseProcStat(procStatFixture.replacingOccurrences(of: "cpu  100", with: "cpu  200")).summary)
        let step = ProcParsers.calculatePercent(priv: priv, curr: curr)
        #expect(abs(step.sumUser - 100) < 0.01 && abs(step.sumUsed - 100) < 0.01)

        let idle = ProcParsers.calculatePercent(priv: priv, curr: priv)
        #expect(idle.sumUsed == 0 && !idle.sumUsed.isNaN && !idle.sumSystem.isInfinite)

        // Past 2^24 jiffies, one-second resolution still holds.
        let highBefore = try #require(ProcParsers.parseProcStat("cpu  4000000000 0 1000000000 90000000000 0 0 0 0 0 0").summary)
        let highAfter = try #require(ProcParsers.parseProcStat("cpu  4000000300 0 1000000100 90000000600 0 0 0 0 0 0").summary)
        #expect(highAfter.idle == 90_000_000_600)
        let high = ProcParsers.calculatePercent(priv: highBefore, curr: highAfter)
        #expect(abs(high.sumUser - 30) < 0.001 && abs(high.sumSystem - 10) < 0.001 && abs(high.sumUsed - 40) < 0.001)

        // Guest time is already counted inside user time.
        let guestBefore = try #require(ProcParsers.parseProcStat("cpu  100 0 0 100 0 0 0 0 0 0").summary)
        let guestAfter = try #require(ProcParsers.parseProcStat("cpu  200 0 0 200 0 0 0 0 100 0").summary)
        #expect(abs(ProcParsers.calculatePercent(priv: guestBefore, curr: guestAfter).sumUser - 50) < 0.001)

        // Old kernels with fewer columns and counter resets.
        let (oldSummary, oldCores) = ProcParsers.parseProcStat("cpu  10 20 30 40 50 60 70\ncpu0 1 2 3 4\n")
        #expect(oldSummary?.softIrq == 70 && oldSummary?.steal == 0 && oldCores["cpu0"]?.idle == 4)
        let resetBefore = try #require(ProcParsers.parseProcStat("cpu  500 0 500 500 0 0 0 0 0 0").summary)
        let resetAfter = try #require(ProcParsers.parseProcStat("cpu  10 0 10 10 0 0 0 0 0 0").summary)
        #expect(ProcParsers.calculatePercent(priv: resetBefore, curr: resetAfter).sumUsed == 0)
    }

    // MARK: - /etc/os-release, /proc/loadavg, /proc/uptime

    @Test(arguments: zip(
        [
            "NAME=\"Ubuntu\"\nVERSION_ID=\"22.04\"\nPRETTY_NAME=\"Ubuntu 22.04.1 LTS\"",
            "NAME=\"Debian GNU/Linux\"",
            "NAME='Fedora Linux'",
            "NAME=Alpine Linux",
            "",
        ],
        ["Ubuntu 22.04.1 LTS", "Debian GNU/Linux", "Fedora Linux", "Alpine Linux", "Generic Linux"]
    ))
    func osReleaseNameStripsQuotesAndPrefersPrettyName(raw: String, expected: String) {
        #expect(ProcParsers.parseOsReleaseName(raw) == expected)
    }

    @Test
    func loadavgParsesValidAndMalformedLines() {
        let load = ProcParsers.parseLoadavg("0.27 0.34 0.39 2/916 23817")
        #expect(abs(load.load1avg - 0.27) < 0.001)
        #expect(abs(load.load5avg - 0.34) < 0.001)
        #expect(abs(load.load15avg - 0.39) < 0.001)
        #expect(load.runningProcess == 2 && load.totalProcess == 916)

        let bad = ProcParsers.parseLoadavg("garbage")
        #expect(bad.load1avg == 0 && bad.totalProcess == 0)
    }

    @Test(arguments: zip(
        ["773229.50 1531748.20\n", "42", "garbage", ""],
        [773_229.5, 42.0, 0.0, 0.0]
    ))
    func parseUptimeReadsFirstField(raw: String, expected: Double) {
        #expect(abs(ProcParsers.parseUptime(raw) - expected) < 0.001)
    }

    // MARK: - merged monitor script & /proc/net/dev

    @Test
    func splitMonitorSectionsAndMonitorScriptInvariants() {
        let merged = """
        <<<RAYON-SECTION:cpu-a>>>
        cpu  100 0 200 1600 50 0 10 0 0 0
        cpu0 50 0 100 800 25 0 5 0 0 0
        <<<RAYON-SECTION:net-a>>>
          eth0: 5000      50    0    0    0     0          0         0     2000      20    0    0    0     0       0          0
        <<<RAYON-SECTION:wait>>>
        <<<RAYON-SECTION:cpu-b>>>
        cpu0 100 0 150 1600 50 0 10 0 0 0
        <<<RAYON-SECTION:uptime>>>
        773229.50 1531748.20
        <<<RAYON-SECTION:hostname>>>
        web-01
        """
        let sections = ProcParsers.splitMonitorSections(merged)
        #expect(sections["cpu-a"]?.contains("cpu0 50") == true)
        #expect(sections["net-a"]?.contains("eth0:") == true)
        #expect(sections["uptime"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "773229.50 1531748.20")
        #expect(sections["hostname"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "web-01")
        #expect(sections["wait"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "")
        #expect(sections["cpu-b"]?.contains("cpu0 50") != true)

        let inlineLookalike = "<<<RAYON-SECTION:df>>>\n/dev/sda1 100 50 50 50% /mnt/<<<RAYON-SECTION:mem>>>-disk"
        let unsplit = ProcParsers.splitMonitorSections(inlineLookalike)
        #expect(unsplit["mem"] == nil && unsplit["df"]?.contains("/mnt/<<<RAYON-SECTION:mem>>>-disk") == true)

        let crlf = ProcParsers.splitMonitorSections("<<<RAYON-SECTION:hostname>>>\r\nweb-01\r\n<<<RAYON-SECTION:uptime>>>\r\n42 84\r\n")
        #expect(crlf["hostname"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "web-01")
        #expect(ProcParsers.parseUptime(crlf["uptime"] ?? "") == 42)

        let fullScript = ServerStatus.monitorScript(includeStatic: true)
        #expect(fullScript.components(separatedBy: "/bin/cat /proc/stat").count - 1 == 1)
        #expect(fullScript.components(separatedBy: "/bin/cat /proc/net/dev").count - 1 == 1)
        #expect(!fullScript.contains("sleep") && !fullScript.contains("top -l"))
        for section in ["cpu", "net", "mem", "df", "uptime", "loadavg", "hostname", "os-release"] {
            #expect(fullScript.contains("echo '\(ServerStatus.sectionMarkerPrefix)\(section)\(ServerStatus.sectionMarkerSuffix)'"))
        }

        let slimScript = ServerStatus.monitorScript(includeStatic: false)
        #expect(slimScript.hasPrefix("LC_ALL=C; export LC_ALL; "))
        #expect(ServerStatus.graphicsScript.hasPrefix("LC_ALL=C; export LC_ALL; "))
        #expect(ServerStatus.monitorCommand(includeStatic: true).hasPrefix("/usr/bin/env LC_ALL=C LANG=C /bin/sh -c '"))
        #expect(ServerStatus.graphicsCommand.hasPrefix("/usr/bin/env LC_ALL=C LANG=C /bin/sh -c '"))
        #expect(!slimScript.contains("os-release") && !slimScript.contains("hostname"))
    }

    @Test
    func netDevRatesComeFromTheDifferenceOverTheInterval() {
        let before = ProcParsers.parseNetDev("""
        Inter-|   Receive                                                |  Transmit
         face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
            lo: 1000      10    0    0    0     0          0         0     1000      10    0    0    0     0       0          0
          eth0: 5000      50    0    0    0     0          0         0     2000      20    0    0    0     0       0          0
          eth1: 9000      50    0    0    0     0          0         0     9000      20    0    0    0     0       0          0
        """)
        let after = ProcParsers.parseNetDev("""
            lo: 1000      10    0    0    0     0          0         0     1000      10    0    0    0     0       0          0
          eth0: 11000     50    0    0    0     0          0         0     2600      20    0    0    0     0       0          0
          eth1: 10        50    0    0    0     0          0         0     10        20    0    0    0     0       0          0
        """)
        #expect(before["eth0"]?.rx == 5000)
        let network = ServerStatus.NetworkInfo(before: before, after: after, interval: 3)
        #expect(network.elements.map(\.device) == ["eth0", "lo"])
        #expect(network.elements.first?.rxBytesPerSec == 2000 && network.elements.first?.txBytesPerSec == 200)
    }

    // MARK: - sampler rounds

    private func linuxRound(user: Int, idle: Int, uptime: String, rx: Int) -> String {
        """
        <<<RAYON-SECTION:platform>>>
        Linux
        <<<RAYON-SECTION:uptime>>>
        \(uptime) 100.00
        <<<RAYON-SECTION:cpu>>>
        cpu  \(user) 0 0 \(idle) 0 0 0 0 0 0
        cpu0 \(user) 0 0 \(idle) 0 0 0 0 0 0
        <<<RAYON-SECTION:net>>>
          eth0: \(rx) 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
        <<<RAYON-SECTION:mem>>>
        \(meminfoFixture)
        <<<RAYON-SECTION:hostname>>>
        web-01
        <<<RAYON-SECTION:os-release>>>
        PRETTY_NAME="Ubuntu 24.04 LTS"
        """
    }

    @Test
    func samplerDiffsCountersKeepsBaselineAcrossEmptyRoundAndProbesGPU() {
        let sampler = ServerStatusSampler()
        let csv = "550.54.14, GPU-1, NVIDIA L4, 24564, 4096, 20468, 95.02, 35, 72, 18"
        #expect(sampler.read(linuxRound(user: 100, idle: 100, uptime: "10.00", rx: 0), graphicsOutput: csv, clientClock: 0) == .baseline)
        #expect(sampler.read("", graphicsOutput: nil, clientClock: 1) == .empty)

        guard case let .status(status) = sampler.read(linuxRound(user: 175, idle: 125, uptime: "12.00", rx: 4000), graphicsOutput: csv, clientClock: 99) else {
            Issue.record("the second non-empty round must read")
            return
        }
        #expect(abs(status.processor.summary.sumUsed - 75) < 0.001)
        #expect(abs((status.processor.cores.first?.sumUser ?? 0) - 75) < 0.001)
        #expect(status.network.elements.first?.rxBytesPerSec == 2000)
        #expect(status.system.hostname == "web-01" && status.system.releaseName == "Ubuntu 24.04 LTS")
        #expect(status.memory.memTotal > 0)
        #expect(status.graphics?.units.first?.name == "NVIDIA L4")

        _ = sampler.read(linuxRound(user: 200, idle: 200, uptime: "13.00", rx: 4000), graphicsOutput: "", clientClock: 2)
        #expect(sampler.probesGraphics)
        _ = sampler.read(linuxRound(user: 250, idle: 250, uptime: "14.00", rx: 4000), graphicsOutput: ServerStatus.noGraphicsMarker + "\n", clientClock: 3)
        #expect(!sampler.probesGraphics)

        sampler.resetConnection()
        #expect(sampler.probesGraphics)
        #expect(sampler.read(linuxRound(user: 300, idle: 300, uptime: "15.00", rx: 4000), graphicsOutput: nil, clientClock: 4) == .baseline)
    }

    // MARK: - df -Pk

    @Test
    func dfPkParsesLongDevicesSpacesAndFullDisks() {
        let dfPkFixture = """
        Filesystem                        1024-blocks     Used Available Capacity Mounted on
        udev                                 8192000        0   8192000       0% /dev
        tmpfs                                1638400   124928   1513472       8% /run
        /dev/mapper/ubuntu--vg-ubuntu--lv   51281224 15994688  32923552      33% /
        tmpfs                                8192000        0   8192000       0% /dev/shm
        tmpfs                                   5120        0      5120       0% /run/lock
        none                                       0        0         0       0% /sys/fs/cgroup
        /dev/sda2                            1959920   251792   1606088      14% /boot
        /dev/sdb1                          976762532 6185396 920562116       1% /media/My Passport
        """
        let elements = ProcParsers.parseDfPk(dfPkFixture)
        #expect(elements.count == 7)
        let root = elements.first { $0.mountPoint == "/" }
        #expect(
            root?.size == ProcParsers.formatKilobytes(51_281_224)
                && root?.used == ProcParsers.formatKilobytes(15_994_688)
                && root?.free == ProcParsers.formatKilobytes(32_923_552)
                && root?.percent == 33
        )
        let mounted = elements.first { $0.mountPoint == "/media/My Passport" }
        #expect(
            mounted?.size == ProcParsers.formatKilobytes(976_762_532)
                && mounted?.used == ProcParsers.formatKilobytes(6_185_396)
        )
        #expect(!elements.contains { $0.mountPoint == "/sys/fs/cgroup" })

        let fullRaw = """
        Filesystem     1024-blocks     Used Available Capacity Mounted on
        /dev/vda1         51281224 51281224         0     100% /
        /dev/vdb1        102400000 97280000         0     100% /data
        /dev/loop3           56832    56832         0     100% /snap/core18/2829
        devfs                  213      213         0     100% /dev
        map auto_home            0        0         0     100% /System/Volumes/Data/home
        """
        let full = ProcParsers.parseDfPk(fullRaw)
        #expect(full.map(\.mountPoint) == ["/", "/data"])
        #expect(full.first?.percent == 100 && full.first?.free == ProcParsers.formatKilobytes(0))
    }

    @Test(arguments: [0, 512, 957_440, 1_945_600])
    func formatKilobytesUsesMemoryByteCountStyle(kb: Int) {
        let expected = ByteCountFormatStyle(
            style: .memory,
            allowedUnits: [.kb, .mb, .gb, .tb, .pb],
            spellsOutZero: false,
            includesActualByteCount: false
        ).format(Int64(kb) * 1024)
        #expect(ProcParsers.formatKilobytes(kb) == expected)
    }
}
