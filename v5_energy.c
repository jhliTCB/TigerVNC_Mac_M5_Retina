// macOS process counters. The reported energy is attributed to this process.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char** argv) {
  if (argc != 2) return 2;
  struct rusage_info_v6 r = {0};
  if (proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V6, (rusage_info_t*)&r)) return 1;
  mach_timebase_info_data_t tb;
  mach_timebase_info(&tb);
  printf("%.9f %.9f\n", (r.ri_user_time+r.ri_system_time)*1e-9*tb.numer/tb.denom, r.ri_energy_nj*1e-9);
  return 0;
}
