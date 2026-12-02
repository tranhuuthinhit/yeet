// Measures which process / system statistics APIs work inside the App Sandbox.
import AppKit
import Darwin
import Foundation

func line(_ s: String) { print(s); fflush(stdout) }
let me = getpid()
line("== probe pid \(me), sandboxed: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)")

// 1. System-wide CPU ticks
var cpuCount: natural_t = 0
var info: processor_info_array_t?
var infoCount: mach_msg_type_number_t = 0
let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
line("host_processor_info: kr=\(kr) cpus=\(cpuCount)")

// 2. System memory
var vm = vm_statistics64()
var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
let kr2 = withUnsafeMutablePointer(to: &vm) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount) }
}
line("host_statistics64 VM: kr=\(kr2) free=\(vm.free_count) compressed=\(vm.compressor_page_count)")

// 3. List of pids
let n = proc_listallpids(nil, 0)
var pids = [pid_t](repeating: 0, count: Int(max(n, 0)) + 64)
let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
line("proc_listallpids: \(got) (errno \(errno))")
let list = Array(pids.prefix(Int(max(got, 0)))).filter { $0 > 0 }

// 4. Per-process info for every pid
var rusageOK = 0, taskInfoOK = 0, nameOK = 0, sameUser = 0, sameUserRusage = 0
let uid = getuid()
var samples: [String] = []
for p in list where p != me {
    var bsd = proc_bsdinfo()
    let isMine = proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && bsd.pbi_uid == uid
    if isMine { sameUser += 1 }
    var name = [CChar](repeating: 0, count: 256)
    if proc_name(p, &name, 256) > 0 { nameOK += 1 }
    var ru = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &ru) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V4, $0) }
    }
    if r == 0 {
        rusageOK += 1
        if isMine { sameUserRusage += 1 }
        if samples.count < 5 {
            samples.append("  \(String(cString: name)) pid \(p): cpu \(ru.ri_user_time + ru.ri_system_time) ns, footprint \(ru.ri_phys_footprint / 1_048_576) MB, energy \(ru.ri_billed_energy)")
        }
    }
    var ti = proc_taskinfo()
    if proc_pidinfo(p, PROC_PIDTASKINFO, 0, &ti, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 { taskInfoOK += 1 }
}
line("other pids: \(list.count - 1), same user: \(sameUser)")
line("proc_name ok: \(nameOK)")
line("proc_pid_rusage ok: \(rusageOK) (same user: \(sameUserRusage))")
line("proc_pidinfo TASKINFO ok: \(taskInfoOK)")
samples.forEach(line)

// 5. sysctl KERN_PROC_ALL
var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
var size = 0
let s1 = sysctl(&mib, 4, nil, &size, nil, 0)
line("sysctl KERN_PROC_ALL: rc=\(s1) bytes=\(size) (~\(size / MemoryLayout<kinfo_proc>.stride) procs)")

// 6. Running GUI apps
line("NSWorkspace.runningApplications: \(NSWorkspace.shared.runningApplications.count)")

// 7. Own process
var own = rusage_info_v4()
let ro = withUnsafeMutablePointer(to: &own) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(me, RUSAGE_INFO_V4, $0) }
}
line("own proc_pid_rusage: rc=\(ro) footprint \(own.ri_phys_footprint / 1_048_576) MB")
