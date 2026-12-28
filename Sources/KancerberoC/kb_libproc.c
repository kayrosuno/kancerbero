#include "KancerberoC.h"

#include <arpa/inet.h>
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_traps.h>
#include <mach/task_info.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/proc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

static uint64_t kb_nonnegative(int32_t value)
{
    return value > 0 ? (uint64_t)value : 0;
}

/*
 * Process identity cache.
 *
 * `proc_name` and `proc_pidpath` are syscalls and the list runs for every
 * process on the machine: at a 2 s cadence with ~900 processes that is
 * thousands of syscalls per tick. A process keeps its executable path for its
 * whole lifetime, so the path is read once per (pid, start time). The name can
 * be retitled with setproctitle, so it is refreshed every
 * KB_IDENTITY_NAME_TTL_MS. Entries not touched by an epoch are dropped, so
 * exited processes never accumulate.
 */
#define KB_IDENTITY_NAME_TTL_MS 10000ULL
#define KB_IDENTITY_INITIAL_CAPACITY 1024

typedef struct {
    int32_t pid;
    uint8_t has_path;
    uint64_t start_time_us;
    uint64_t name_checked_ms;
    uint64_t seen_epoch;
    char name[KB_NAME_MAX];
    char path[KB_PATH_MAX];
} kb_identity_entry;

static pthread_mutex_t g_identity_mutex = PTHREAD_MUTEX_INITIALIZER;
static kb_identity_entry **g_identity_table = NULL;
static size_t g_identity_capacity = 0;
static size_t g_identity_count = 0;
static uint64_t g_identity_epoch = 0;

static uint64_t kb_now_ms(void)
{
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
        return 0;
    }
    return (uint64_t)now.tv_sec * 1000ULL + (uint64_t)now.tv_nsec / 1000000ULL;
}

static size_t kb_identity_slot(int32_t pid, size_t capacity)
{
    return (size_t)((uint32_t)pid * 2654435761u) & (capacity - 1);
}

/* Caller holds the mutex. Rebuilds the table, dropping entries older than
   `prune_epoch` when `prune_epoch` is non-zero. */
static int kb_identity_rebuild_locked(size_t capacity, uint64_t prune_epoch)
{
    kb_identity_entry **table =
        (kb_identity_entry **)calloc(capacity, sizeof(kb_identity_entry *));
    if (!table) {
        return -1;
    }
    size_t kept = 0;
    for (size_t index = 0; index < g_identity_capacity; index++) {
        kb_identity_entry *entry = g_identity_table[index];
        if (!entry) {
            continue;
        }
        if (prune_epoch != 0 && entry->seen_epoch < prune_epoch) {
            free(entry);
            continue;
        }
        size_t slot = kb_identity_slot(entry->pid, capacity);
        while (table[slot]) {
            slot = (slot + 1) & (capacity - 1);
        }
        table[slot] = entry;
        kept++;
    }
    free(g_identity_table);
    g_identity_table = table;
    g_identity_capacity = capacity;
    g_identity_count = kept;
    return 0;
}

static uint64_t kb_identity_begin_epoch(void)
{
    pthread_mutex_lock(&g_identity_mutex);
    g_identity_epoch++;
    uint64_t epoch = g_identity_epoch;
    pthread_mutex_unlock(&g_identity_mutex);
    return epoch;
}

/* Caller holds the mutex. Returns the entry for (pid, start time), creating it
   or resetting it when the PID was reused. NULL on allocation failure. */
static kb_identity_entry *kb_identity_slot_locked(int32_t pid, uint64_t start,
                                                  uint64_t epoch)
{
    if (g_identity_capacity == 0) {
        if (kb_identity_rebuild_locked(KB_IDENTITY_INITIAL_CAPACITY, 0) != 0) {
            return NULL;
        }
    } else if ((g_identity_count + 1) * 2 >= g_identity_capacity) {
        if (kb_identity_rebuild_locked(g_identity_capacity * 2, 0) != 0) {
            return NULL;
        }
    }

    size_t mask = g_identity_capacity - 1;
    size_t slot = kb_identity_slot(pid, g_identity_capacity);
    for (size_t probe = 0; probe <= mask; probe++) {
        kb_identity_entry *entry = g_identity_table[slot];
        if (!entry) {
            break;
        }
        if (entry->pid == pid) {
            if (entry->start_time_us == start) {
                entry->seen_epoch = epoch;
                return entry;
            }
            /* The PID now belongs to another process: its name and path are
               stale. */
            memset(entry->name, 0, sizeof(entry->name));
            memset(entry->path, 0, sizeof(entry->path));
            entry->has_path = 0;
            entry->name_checked_ms = 0;
            entry->start_time_us = start;
            entry->seen_epoch = epoch;
            return entry;
        }
        slot = (slot + 1) & mask;
    }

    kb_identity_entry *created =
        (kb_identity_entry *)calloc(1, sizeof(kb_identity_entry));
    if (!created) {
        return NULL;
    }
    created->pid = pid;
    created->start_time_us = start;
    created->seen_epoch = epoch;
    g_identity_table[slot] = created;
    g_identity_count++;
    return created;
}

/* Drops entries this epoch did not touch. In the steady state nothing died,
   so this is one pass over the table and no allocation. */
static void kb_identity_prune(uint64_t epoch)
{
    pthread_mutex_lock(&g_identity_mutex);
    int dead = 0;
    for (size_t index = 0; index < g_identity_capacity; index++) {
        kb_identity_entry *entry = g_identity_table[index];
        if (entry && entry->seen_epoch < epoch) {
            dead = 1;
            break;
        }
    }
    if (dead) {
        size_t capacity = g_identity_capacity >= KB_IDENTITY_INITIAL_CAPACITY
            ? g_identity_capacity : KB_IDENTITY_INITIAL_CAPACITY;
        (void)kb_identity_rebuild_locked(capacity, epoch);
    }
    pthread_mutex_unlock(&g_identity_mutex);
}

static void kb_fill_uncached_name(kb_process *item,
                                  const struct kinfo_proc *entry)
{
    int name_length = proc_name((pid_t)item->pid, item->name,
                                (uint32_t)sizeof(item->name));
    if (name_length <= 0) {
        strncpy(item->name, entry->kp_proc.p_comm, sizeof(item->name) - 1);
        item->name[sizeof(item->name) - 1] = '\0';
    }
    if (item->pid == 0 && item->name[0] == '\0') {
        strncpy(item->name, "kernel_task", sizeof(item->name) - 1);
        item->name[sizeof(item->name) - 1] = '\0';
    }
}

static void kb_fill_identity(kb_process *item, const struct kinfo_proc *entry,
                             uint64_t epoch)
{
    pid_t pid = entry->kp_proc.p_pid;
    item->pid = (int32_t)pid;
    item->ppid = (int32_t)entry->kp_eproc.e_ppid;
    item->pgid = (int32_t)entry->kp_eproc.e_pgid;
    item->uid = (uint32_t)entry->kp_eproc.e_ucred.cr_uid;
    item->start_time_us =
        (uint64_t)entry->kp_proc.p_starttime.tv_sec * 1000000ULL +
        (uint64_t)entry->kp_proc.p_starttime.tv_usec;
    item->nice = (int32_t)entry->kp_proc.p_nice;
    item->status = (uint32_t)entry->kp_proc.p_stat;
    item->has_task_info = 0;

    uint64_t now = kb_now_ms();
    pthread_mutex_lock(&g_identity_mutex);
    kb_identity_entry *cached =
        kb_identity_slot_locked(item->pid, item->start_time_us, epoch);
    if (!cached) {
        kb_fill_uncached_name(item, entry);
    } else {
        if (cached->name[0] == '\0' || now == 0
            || now < cached->name_checked_ms
            || (now - cached->name_checked_ms) >= KB_IDENTITY_NAME_TTL_MS) {
            kb_process scratch;
            memset(&scratch, 0, sizeof(scratch));
            scratch.pid = item->pid;
            kb_fill_uncached_name(&scratch, entry);
            memcpy(cached->name, scratch.name, sizeof(cached->name));
            cached->name_checked_ms = now;
        }
        memcpy(item->name, cached->name, sizeof(item->name));
    }
    pthread_mutex_unlock(&g_identity_mutex);
}

/* Executable path from the cache. The path is immutable for a given (pid,
   start time), so a failed read is cached as well: retrying it every tick is
   exactly what this cache exists to avoid. */
static void kb_fill_path(kb_process *item, uint64_t epoch)
{
    pthread_mutex_lock(&g_identity_mutex);
    kb_identity_entry *cached =
        kb_identity_slot_locked(item->pid, item->start_time_us, epoch);
    if (!cached) {
        item->path[0] = '\0';
        if (proc_pidpath((pid_t)item->pid, item->path,
                         (uint32_t)sizeof(item->path)) <= 0) {
            item->path[0] = '\0';
        }
        item->path[sizeof(item->path) - 1] = '\0';
    } else {
        if (!cached->has_path) {
            cached->path[0] = '\0';
            if (proc_pidpath((pid_t)item->pid, cached->path,
                             (uint32_t)sizeof(cached->path)) > 0) {
                cached->path[sizeof(cached->path) - 1] = '\0';
            }
            cached->has_path = 1;
        }
        memcpy(item->path, cached->path, sizeof(item->path));
    }
    pthread_mutex_unlock(&g_identity_mutex);
}

/*
 * Lists every process the kernel exposes, including kernel_task (PID 0), using
 * KERN_PROC_ALL. Unlike proc_listallpids + proc_pidinfo, this never drops a
 * process whose task/BSD info is unreadable without root; identity comes from
 * kinfo_proc and only the counters fall back to has_task_info = 0.
 */
int kb_process_metadata_list(kb_process **out, size_t *count)
{
    if (!out || !count) {
        return -1;
    }
    *out = NULL;
    *count = 0;

    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) {
        return -1;
    }

    struct kinfo_proc *procs = NULL;
    size_t capacity = size;
    int filled = 0;
    for (int attempt = 0; attempt < 5; attempt++) {
        capacity += capacity / 4 + 64 * sizeof(struct kinfo_proc);
        struct kinfo_proc *grown = (struct kinfo_proc *)realloc(procs, capacity);
        if (!grown) {
            free(procs);
            return -1;
        }
        procs = grown;
        size = capacity;
        if (sysctl(mib, 4, procs, &size, NULL, 0) == 0) {
            filled = 1;
            break;
        }
        if (errno != ENOMEM) {
            free(procs);
            return -1;
        }
    }
    if (!filled) {
        free(procs);
        return -1;
    }

    size_t found = size / sizeof(struct kinfo_proc);
    kb_process *items = (kb_process *)calloc(found ? found : 1,
                                             sizeof(kb_process));
    if (!items) {
        free(procs);
        return -1;
    }
    uint64_t epoch = kb_identity_begin_epoch();
    for (size_t index = 0; index < found; index++) {
        kb_fill_identity(&items[index], &procs[index], epoch);
    }
    free(procs);
    kb_identity_prune(epoch);
    *out = items;
    *count = found;
    return 0;
}

int kb_process_list(kb_process **out, size_t *count)
{
    if (kb_process_metadata_list(out, count) != 0) {
        return -1;
    }
    kb_process *items = *out;
    uint64_t epoch = kb_identity_begin_epoch();
    int is_root = geteuid() == 0;
    for (size_t index = 0; index < *count; index++) {
        kb_process *item = &items[index];
        pid_t pid = (pid_t)item->pid;
        kb_fill_path(item, epoch);

        struct proc_taskallinfo all;
        memset(&all, 0, sizeof(all));
        /*
         * Task counters require privileges for other users' processes. When
         * they are unreadable we keep the process (identity from kinfo_proc)
         * and leave has_task_info = 0; the root daemon reads all of them.
         */
        int rc = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0,
                              &all, (int)sizeof(all));
        if (rc == (int)sizeof(all) &&
            (all.ptinfo.pti_threadnum > 0 ||
             all.ptinfo.pti_total_user > 0 ||
             all.ptinfo.pti_total_system > 0)) {
            item->cpu_user_ticks = all.ptinfo.pti_total_user;
            item->cpu_system_ticks = all.ptinfo.pti_total_system;
            item->resident_bytes = all.ptinfo.pti_resident_size;
            item->virtual_bytes = all.ptinfo.pti_virtual_size;
            item->threads = (uint32_t)all.ptinfo.pti_threadnum;
            item->running_threads = (uint32_t)all.ptinfo.pti_numrunning;
            item->priority = (int32_t)all.ptinfo.pti_priority;
            item->page_ins = all.ptinfo.pti_pageins > 0
                ? (uint64_t)all.ptinfo.pti_pageins
                : 0;
            item->mach_syscalls =
                kb_nonnegative(all.ptinfo.pti_syscalls_mach);
            item->unix_syscalls =
                kb_nonnegative(all.ptinfo.pti_syscalls_unix);
            item->messages_sent =
                kb_nonnegative(all.ptinfo.pti_messages_sent);
            item->messages_received =
                kb_nonnegative(all.ptinfo.pti_messages_received);
            item->context_switches = kb_nonnegative(all.ptinfo.pti_csw);
            item->faults = kb_nonnegative(all.ptinfo.pti_faults);
            item->has_task_info = 1;
        }

        /*
         * Task info and rusage require privileges for other users' processes.
         * When the task info was unreadable and this process is not root,
         * proc_pid_rusage is going to fail as well: skip the syscall instead
         * of paying for it on every tick.
         */
        if (!item->has_task_info && !is_root) {
            continue;
        }

        struct rusage_info_v6 usage;
        memset(&usage, 0, sizeof(usage));
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6,
                            (rusage_info_t *)&usage) == 0) {
            item->energy_nj = usage.ri_energy_nj;
            item->penergy_nj = usage.ri_penergy_nj;
            item->interrupt_wkups = usage.ri_interrupt_wkups;
            item->pkg_idle_wkups = usage.ri_pkg_idle_wkups;
            item->diskio_bytes_read = usage.ri_diskio_bytesread;
            item->diskio_bytes_written = usage.ri_diskio_byteswritten;
            item->logical_writes = usage.ri_logical_writes;
            item->phys_footprint = usage.ri_phys_footprint;
            if (usage.ri_pageins > 0) {
                item->page_ins = usage.ri_pageins;
            }
            item->has_rusage = 1;
        }
    }
    kb_identity_prune(epoch);
    return 0;
}

void kb_process_list_free(kb_process *items)
{
    free(items);
}

int kb_process_energy_read(int32_t pid, uint64_t *energy_nj,
                           uint64_t *interrupt_wkups, uint64_t *pkg_idle_wkups)
{
    if (pid <= 0) {
        return -1;
    }
    struct rusage_info_v6 usage;
    memset(&usage, 0, sizeof(usage));
    if (proc_pid_rusage((pid_t)pid, RUSAGE_INFO_V6,
                        (rusage_info_t *)&usage) != 0) {
        return -1;
    }
    if (energy_nj) {
        *energy_nj = usage.ri_energy_nj;
    }
    if (interrupt_wkups) {
        *interrupt_wkups = usage.ri_interrupt_wkups;
    }
    if (pkg_idle_wkups) {
        *pkg_idle_wkups = usage.ri_pkg_idle_wkups;
    }
    return 0;
}

int kb_process_io_read(int32_t pid, uint64_t *bytes_read,
                       uint64_t *bytes_written, uint64_t *logical_writes)
{
    if (pid <= 0) {
        return -1;
    }
    struct rusage_info_v6 usage;
    memset(&usage, 0, sizeof(usage));
    if (proc_pid_rusage((pid_t)pid, RUSAGE_INFO_V6,
                        (rusage_info_t *)&usage) != 0) {
        return -1;
    }
    if (bytes_read) {
        *bytes_read = usage.ri_diskio_bytesread;
    }
    if (bytes_written) {
        *bytes_written = usage.ri_diskio_byteswritten;
    }
    if (logical_writes) {
        *logical_writes = usage.ri_logical_writes;
    }
    return 0;
}

int kb_process_counters_read(int32_t pid,
                             uint64_t *mach_syscalls,
                             uint64_t *unix_syscalls,
                             uint64_t *messages_sent,
                             uint64_t *messages_received,
                             uint64_t *context_switches,
                             uint64_t *faults,
                             uint64_t *page_ins)
{
    if (pid <= 0) {
        return -1;
    }
    struct proc_taskallinfo all;
    memset(&all, 0, sizeof(all));
    int rc = proc_pidinfo((pid_t)pid, PROC_PIDTASKALLINFO, 0,
                          &all, (int)sizeof(all));
    if (rc != (int)sizeof(all) ||
        (all.ptinfo.pti_threadnum == 0 &&
         all.ptinfo.pti_total_user == 0 &&
         all.ptinfo.pti_total_system == 0)) {
        return -1;
    }
    if (mach_syscalls) {
        *mach_syscalls = kb_nonnegative(all.ptinfo.pti_syscalls_mach);
    }
    if (unix_syscalls) {
        *unix_syscalls = kb_nonnegative(all.ptinfo.pti_syscalls_unix);
    }
    if (messages_sent) {
        *messages_sent = kb_nonnegative(all.ptinfo.pti_messages_sent);
    }
    if (messages_received) {
        *messages_received = kb_nonnegative(all.ptinfo.pti_messages_received);
    }
    if (context_switches) {
        *context_switches = kb_nonnegative(all.ptinfo.pti_csw);
    }
    if (faults) {
        *faults = kb_nonnegative(all.ptinfo.pti_faults);
    }
    if (page_ins) {
        *page_ins = all.ptinfo.pti_pageins > 0
            ? (uint64_t)all.ptinfo.pti_pageins
            : 0;
    }
    return 0;
}

int kb_task_vm_info_read(int32_t pid, uint64_t *private_bytes,
                         uint64_t *shared_bytes, uint64_t *phys_footprint)
{
    if (pid <= 0) {
        return -1;
    }
    mach_port_t task = MACH_PORT_NULL;
    /*
     * task_name_for_pid is the same-uid friendly path (no entitlements needed)
     * and its name port still allows task_info(TASK_VM_INFO). Fall back to the
     * stronger task_for_pid when the caller is root or entitled.
     */
    kern_return_t kr = task_name_for_pid(mach_task_self(), (pid_t)pid, &task);
    if (kr != KERN_SUCCESS) {
        kr = task_for_pid(mach_task_self(), (pid_t)pid, &task);
    }
    if (kr != KERN_SUCCESS) {
        return -1;
    }

    task_vm_info_data_t info;
    memset(&info, 0, sizeof(info));
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kr = task_info(task, TASK_VM_INFO, (task_info_t)&info, &count);
    mach_port_deallocate(mach_task_self(), task);
    if (kr != KERN_SUCCESS) {
        return -1;
    }

    if (private_bytes) {
        *private_bytes = (uint64_t)info.internal;
    }
    if (shared_bytes) {
        *shared_bytes = (uint64_t)info.external;
    }
    if (phys_footprint) {
        *phys_footprint = (uint64_t)info.phys_footprint;
    }
    return 0;
}

int kb_process_path(int32_t pid, char *buffer, size_t size)
{
    if (!buffer || size == 0) {
        return -1;
    }
    int rc = proc_pidpath(pid, buffer, (uint32_t)size);
    if (rc <= 0) {
        buffer[0] = '\0';
        return -1;
    }
    return rc;
}

static struct proc_fdinfo *kb_open_fd_list(int32_t pid, size_t *count)
{
    *count = 0;
    int needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (needed <= 0) {
        return NULL;
    }
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)needed);
    if (!fds) {
        return NULL;
    }
    int got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, needed);
    if (got <= 0) {
        free(fds);
        return NULL;
    }
    *count = (size_t)got / sizeof(struct proc_fdinfo);
    return fds;
}

static void kb_fill_endpoint(const struct in_sockinfo *info, uint8_t family,
                             uint8_t *local, uint8_t *remote,
                             uint16_t *local_port, uint16_t *remote_port)
{
    int isIPv4 = (info->insi_vflag & INI_IPV4) != 0;
    if (isIPv4) {
        memcpy(local, &info->insi_laddr.ina_46.i46a_addr4, 4);
        memcpy(remote, &info->insi_faddr.ina_46.i46a_addr4, 4);
    } else {
        memcpy(local, &info->insi_laddr.ina_6, 16);
        memcpy(remote, &info->insi_faddr.ina_6, 16);
    }
    (void)family;
    *local_port = ntohs((uint16_t)info->insi_lport);
    *remote_port = ntohs((uint16_t)info->insi_fport);
}

int kb_socket_list(int32_t pid, kb_socket **out, size_t *count)
{
    if (!out || !count) {
        return -1;
    }
    *out = NULL;
    *count = 0;

    size_t fd_count = 0;
    struct proc_fdinfo *fds = kb_open_fd_list(pid, &fd_count);
    if (!fds) {
        return -1;
    }

    kb_socket *items = (kb_socket *)calloc(fd_count ? fd_count : 1, sizeof(kb_socket));
    if (!items) {
        free(fds);
        return -1;
    }

    size_t cursor = 0;
    for (size_t i = 0; i < fd_count; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo info;
        memset(&info, 0, sizeof(info));
        int rc = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO,
                                &info, (int)sizeof(info));
        if (rc != (int)sizeof(info)) {
            continue;
        }
        kb_socket *item = &items[cursor++];
        item->pid = pid;
        item->fd = fds[i].proc_fd;
        item->family = info.psi.soi_family;
        item->protocol = info.psi.soi_protocol;
        item->type = info.psi.soi_type;
        item->state = -1;

        const struct in_sockinfo *in = NULL;
        if (info.psi.soi_kind == SOCKINFO_TCP) {
            in = &info.psi.soi_proto.pri_tcp.tcpsi_ini;
            item->state = info.psi.soi_proto.pri_tcp.tcpsi_state;
        } else if (info.psi.soi_kind == SOCKINFO_IN) {
            in = &info.psi.soi_proto.pri_in;
        }
        if (in) {
            item->family = (in->insi_vflag & INI_IPV6) ? 6 : 4;
            kb_fill_endpoint(in, (uint8_t)item->family, item->local_addr,
                             item->remote_addr, &item->local_port, &item->remote_port);
        }
    }

    free(fds);
    *out = items;
    *count = cursor;
    return 0;
}

void kb_socket_list_free(kb_socket *items)
{
    free(items);
}

#define KB_SOCKET_MAX_UNIQUE 16384

typedef struct {
    uint64_t *slots;
    size_t capacity;
    size_t count;
} kb_token_set;

static uint64_t kb_token_hash(uint64_t value)
{
    value ^= value >> 33;
    value *= 0xff51afd7ed558ccdULL;
    value ^= value >> 33;
    value *= 0xc4ceb9fe1a85ec53ULL;
    value ^= value >> 33;
    return value;
}

static int kb_token_set_init(kb_token_set *set, size_t hint)
{
    size_t capacity = 64;
    while (capacity < hint * 2) {
        capacity <<= 1;
    }
    set->slots = (uint64_t *)calloc(capacity, sizeof(uint64_t));
    if (!set->slots) {
        set->capacity = 0;
        set->count = 0;
        return -1;
    }
    set->capacity = capacity;
    set->count = 0;
    return 0;
}

static void kb_token_set_free(kb_token_set *set)
{
    free(set->slots);
    set->slots = NULL;
    set->capacity = 0;
    set->count = 0;
}

static int kb_token_set_grow(kb_token_set *set)
{
    size_t new_capacity = set->capacity * 2;
    uint64_t *slots = (uint64_t *)calloc(new_capacity, sizeof(uint64_t));
    if (!slots) {
        return -1;
    }
    size_t mask = new_capacity - 1;
    for (size_t i = 0; i < set->capacity; i++) {
        uint64_t token = set->slots[i];
        if (token == 0) {
            continue;
        }
        size_t index = (size_t)kb_token_hash(token) & mask;
        while (slots[index] != 0) {
            index = (index + 1) & mask;
        }
        slots[index] = token;
    }
    free(set->slots);
    set->slots = slots;
    set->capacity = new_capacity;
    return 0;
}

/* Returns 1 when the token is new, 0 when already present, -1 on failure. */
static int kb_token_set_insert(kb_token_set *set, uint64_t token)
{
    if (token == 0) {
        return 1;
    }
    if ((set->count + 1) * 10 >= set->capacity * 7) {
        if (kb_token_set_grow(set) != 0) {
            return -1;
        }
    }
    size_t mask = set->capacity - 1;
    size_t index = (size_t)kb_token_hash(token) & mask;
    while (set->slots[index] != 0) {
        if (set->slots[index] == token) {
            return 0;
        }
        index = (index + 1) & mask;
    }
    set->slots[index] = token;
    set->count++;
    return 1;
}

static struct proc_fdinfo *kb_open_fd_list_status(int32_t pid, size_t *count,
                                                  int *restricted)
{
    *count = 0;
    *restricted = 0;
    int needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (needed < 0) {
        *restricted = 1;
        return NULL;
    }
    if (needed == 0) {
        return NULL;
    }
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)needed);
    if (!fds) {
        return NULL;
    }
    int got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, needed);
    if (got < 0) {
        *restricted = 1;
        free(fds);
        return NULL;
    }
    if (got == 0) {
        free(fds);
        return NULL;
    }
    *count = (size_t)got / sizeof(struct proc_fdinfo);
    return fds;
}

static void kb_socket_record_signature(kb_socket_summary *summary,
                                       int32_t family, int32_t type,
                                       int32_t protocol)
{
    for (uint32_t i = 0; i < summary->signature_count; i++) {
        const kb_socket_signature *seen = &summary->signatures[i];
        if (seen->family == family && seen->type == type
            && seen->protocol_number == protocol) {
            return;
        }
    }
    if (summary->signature_count >= KB_SOCKET_MAX_SIGNATURES) {
        summary->signatures_truncated = 1;
        return;
    }
    kb_socket_signature *sig =
        &summary->signatures[summary->signature_count++];
    sig->family = family;
    sig->type = type;
    sig->protocol_number = protocol;
}

static void kb_classify_socket(const struct socket_fdinfo *info,
                               kb_socket_summary *summary)
{
    int family = info->psi.soi_family;
    int kind = info->psi.soi_kind;
    int type = info->psi.soi_type;
    int protocol = info->psi.soi_protocol;

    /* Record the real triple before the family normalization below: the UI
       filters domain/type/protocol independently and needs AF_INET/AF_INET6,
       not the 4/6 bucket. */
    kb_socket_record_signature(summary, info->psi.soi_family,
                               info->psi.soi_type, info->psi.soi_protocol);

    if (kind == SOCKINFO_TCP) {
        family = (info->psi.soi_proto.pri_tcp.tcpsi_ini.insi_vflag & INI_IPV6) ? 6 : 4;
    } else if (kind == SOCKINFO_IN) {
        family = (info->psi.soi_proto.pri_in.insi_vflag & INI_IPV6) ? 6 : 4;
    } else if (kind == SOCKINFO_UN) {
        family = AF_UNIX;
    } else if (family == AF_INET) {
        family = 4;
    } else if (family == AF_INET6) {
        family = 6;
    }

    switch (type) {
    case SOCK_STREAM: summary->stream++; break;
    case SOCK_DGRAM: summary->dgram++; break;
    case SOCK_RAW: summary->raw_type++; break;
    case SOCK_SEQPACKET: summary->seqpacket++; break;
    default: summary->other_type++; break;
    }

    if (family == AF_UNIX) {
        summary->unix_count++;
    } else if (family == 4 || family == 6) {
        if (type == SOCK_RAW || protocol == IPPROTO_RAW
            || (protocol != IPPROTO_TCP && protocol != IPPROTO_UDP)) {
            if (family == 6) {
                summary->raw6++;
            } else {
                summary->raw4++;
            }
            /* Keep the real protocol so the UI can show ICMP, SCTP… instead of
             * the generic RAW bucket. TCP/UDP raw sockets stay in the fallback. */
            if (protocol != IPPROTO_TCP && protocol != IPPROTO_UDP
                && protocol >= 0 && protocol < 256) {
                summary->inet_protocols[protocol >> 6] |=
                    (uint64_t)1 << (protocol & 63);
            }
        } else if (protocol == IPPROTO_TCP) {
            if (family == 6) {
                summary->tcp6++;
            } else {
                summary->tcp4++;
            }
        } else if (protocol == IPPROTO_UDP) {
            if (family == 6) {
                summary->udp6++;
            } else {
                summary->udp4++;
            }
        } else {
            summary->other++;
        }
    } else {
        summary->other++;
        if (family >= 0 && family < 64) {
            summary->other_families |= (uint64_t)1 << family;
        }
    }
    summary->total++;
}

int kb_socket_summary_all(const int32_t *pids, size_t pid_count,
                          kb_socket_summary **out, size_t *out_count)
{
    if (!out || !out_count) {
        return -1;
    }
    *out = NULL;
    *out_count = 0;
    if (pid_count == 0 || !pids) {
        return 0;
    }

    kb_socket_summary *items =
        (kb_socket_summary *)calloc(pid_count, sizeof(kb_socket_summary));
    if (!items) {
        return -1;
    }

    for (size_t i = 0; i < pid_count; i++) {
        int32_t pid = pids[i];
        kb_socket_summary *summary = &items[i];
        summary->pid = pid;
        if (pid <= 0) {
            summary->restricted = 1;
            continue;
        }

        size_t fd_count = 0;
        int restricted = 0;
        struct proc_fdinfo *fds =
            kb_open_fd_list_status(pid, &fd_count, &restricted);
        summary->restricted = restricted ? 1 : 0;
        if (!fds) {
            continue;
        }

        kb_token_set seen;
        if (kb_token_set_init(&seen, fd_count) != 0) {
            summary->truncated = 1;
            summary->signatures_truncated = 1;
            free(fds);
            continue;
        }

        for (size_t fd_index = 0; fd_index < fd_count; fd_index++) {
            if (fds[fd_index].proc_fdtype != PROX_FDTYPE_SOCKET) {
                continue;
            }

            struct socket_fdinfo info;
            memset(&info, 0, sizeof(info));
            int rc = proc_pidfdinfo(pid, fds[fd_index].proc_fd,
                                    PROC_PIDFDSOCKETINFO, &info,
                                    (int)sizeof(info));
            if (rc != (int)sizeof(info)) {
                continue;
            }

            summary->fds++;
            int inserted = kb_token_set_insert(&seen, info.psi.soi_so);
            if (inserted < 0) {
                summary->truncated = 1;
                break;
            }
            if (inserted == 0) {
                continue;
            }
            if (summary->total >= KB_SOCKET_MAX_UNIQUE) {
                summary->truncated = 1;
                break;
            }
            kb_classify_socket(&info, summary);
        }

        kb_token_set_free(&seen);
        free(fds);
        if (summary->truncated) {
            summary->signatures_truncated = 1;
        }
    }

    *out = items;
    *out_count = pid_count;
    return 0;
}

void kb_socket_summary_free(kb_socket_summary *items)
{
    free(items);
}

int kb_open_file_list(int32_t pid, kb_open_file **out, size_t *count)
{
    if (!out || !count) {
        return -1;
    }
    *out = NULL;
    *count = 0;

    size_t fd_count = 0;
    struct proc_fdinfo *fds = kb_open_fd_list(pid, &fd_count);
    if (!fds) {
        return -1;
    }

    kb_open_file *items = (kb_open_file *)calloc(fd_count ? fd_count : 1, sizeof(kb_open_file));
    if (!items) {
        free(fds);
        return -1;
    }

    size_t cursor = 0;
    for (size_t i = 0; i < fd_count; i++) {
        kb_open_file *item = &items[cursor++];
        item->fd = fds[i].proc_fd;
        item->type = fds[i].proc_fdtype;

        if (fds[i].proc_fdtype == PROX_FDTYPE_VNODE) {
            struct vnode_fdinfowithpath info;
            memset(&info, 0, sizeof(info));
            int rc = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO,
                                    &info, (int)sizeof(info));
            if (rc == (int)sizeof(info)) {
                strncpy(item->path, info.pvip.vip_path, sizeof(item->path) - 1);
                item->size = (uint64_t)info.pvip.vip_vi.vi_stat.vst_size;
            }
        }
    }

    free(fds);
    *out = items;
    *count = cursor;
    return 0;
}

void kb_open_file_list_free(kb_open_file *items)
{
    free(items);
}
