// Darwin (macOS / iOS) shims for the Linux and Android calls the native host makes. Force-included on Apple builds
// (Makefile: -include darwin_compat.h), so the shared sources keep their Linux spelling.
#pragma once

#ifdef __APPLE__

#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <unistd.h>

// The kernel thread id (64-bit on Darwin; the host only logs it and compares it).
static inline int gettid(void) {
    uint64_t tid = 0;
    pthread_threadid_np(NULL, &tid);
    return (int)tid;
}

// struct stat: Linux st_mtim is st_mtimespec on Darwin.
#ifndef st_mtim
#define st_mtim st_mtimespec
#endif

// posix_fadvise(WILLNEED): Darwin has read-ahead per descriptor instead.
#ifndef POSIX_FADV_WILLNEED
#define POSIX_FADV_WILLNEED 3
static inline int posix_fadvise(int fd, off_t offset, off_t len, int advice) {
    (void)offset;
    (void)len;
    (void)advice;
    return fcntl(fd, F_RDAHEAD, 1) == -1 ? errno : 0;
}
#endif

// process_vm_readv on our own process (debug console: reads guest memory without faulting on unmapped pages).
static inline ssize_t process_vm_readv(pid_t pid, const struct iovec* local, unsigned long liovcnt,
                                       const struct iovec* remote, unsigned long riovcnt, unsigned long flags) {
    (void)pid;
    (void)flags;
    if (liovcnt != 1 || riovcnt != 1 || local[0].iov_len < remote[0].iov_len) {
        errno = EINVAL;
        return -1;
    }
    vm_size_t got = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)remote[0].iov_base, remote[0].iov_len,
                                         (vm_address_t)local[0].iov_base, &got);
    if (kr != KERN_SUCCESS) {
        errno = EFAULT;
        return -1;
    }
    return (ssize_t)got;
}

// Free physical memory in bytes (GlobalMemoryStatusEx). iOS: what this process may still allocate before jetsam
// (os_proc_available_memory); macOS: free + inactive pages.
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <os/proc.h>
#endif
static inline uint64_t M2AvailPhysBytes(void) {
#if TARGET_OS_IPHONE
    // 0 in the simulator (no jetsam limit there) and for a process without a limit: then the system's free pages.
    uint64_t limited = (uint64_t)os_proc_available_memory();
    if (limited) return limited;
#endif
    vm_statistics64_data_t vs;
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vs, &n) != KERN_SUCCESS) return 0;
    return ((uint64_t)vs.free_count + vs.inactive_count) * (uint64_t)vm_page_size;
}

// The memory this process is charged with (its footprint, what jetsam counts), in bytes; for the statistics panel.
static inline uint64_t M2UsedPhysBytes(void) {
    task_vm_info_data_t vi;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n) != KERN_SUCCESS) return 0;
    return (uint64_t)vi.phys_footprint;
}

// Signal context registers (arm64 Darwin: uc_mcontext is a pointer to __darwin_mcontext64).
#if defined(__aarch64__)
#define M2_UC_PC(uc) ((uintptr_t)(uc)->uc_mcontext->__ss.__pc)
#define M2_UC_LR(uc) ((uintptr_t)(uc)->uc_mcontext->__ss.__lr)
#elif defined(__x86_64__)
#define M2_UC_PC(uc) ((uintptr_t)(uc)->uc_mcontext->__ss.__rip)
#define M2_UC_LR(uc) ((uintptr_t)0)
#endif

#endif  // __APPLE__
