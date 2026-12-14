// Read only the PIDs reported by this test's Electron instance.
#include <mach/mach_time.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>

int main(int argc, char **argv) {
    mach_timebase_info_data_t clock;
    mach_timebase_info(&clock);
    for (int i = 1; i < argc; ++i) {
        int pid = atoi(argv[i]);
        struct rusage_info_v4 info = {0};
        if (pid < 1 || proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info)) {
            perror("proc_pid_rusage");
            return 1;
        }
        printf("%d %llu %llu %llu\n", pid, (unsigned long long)info.ri_phys_footprint,
               (unsigned long long)info.ri_resident_size, (unsigned long long)(info.ri_user_time + info.ri_system_time) * clock.numer / clock.denom);
    }
    return 0;
}
