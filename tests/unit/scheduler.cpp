// Unit test of the scheduler's minute bookkeeping, with the clock given as
// a minute number: forward jumps, backward jumps, repeated minutes.
#define main cron_main
#include "cron.cpp"
#undef main

#include <iostream>

namespace {

int failed = 0;

std::string show(const std::vector<long> &v) {
  std::string s = "{";
  for (std::size_t i = 0; i < v.size(); ++i) s += (i ? "," : "") + std::to_string(v[i]);
  return s + "}";
}

void expect(const std::string &name, const std::vector<long> &got, const std::vector<long> &want) {
  if (got == want) {
    std::cout << "  PASS  " << name << std::endl;
  } else {
    ++failed;
    std::cout << "  FAIL  " << name << ": got " << show(got) << ", expected " << show(want) << std::endl;
  }
}

// every minute the clock shows, in order; returns what ran per minute, in total
std::vector<long> run_clock(long &last, const std::vector<long> &clock) {
  std::vector<long> ran;
  for (long minute : clock)
    for (long m : due_minutes(last, minute)) ran.push_back(m);
  return ran;
}

}  // namespace

int main() {
  long last = 100;
  expect("next_minute_runs", due_minutes(last, 101), {101});
  expect("same_minute_runs_nothing", due_minutes(last, 101), {});

  last = 100;
  expect("forward_jump_within_catch_up_runs_every_minute", due_minutes(last, 105), {101, 102, 103, 104, 105});
  last = 100;
  expect("forward_jump_beyond_catch_up_runs_current_minute", due_minutes(last, 106), {106});

  last = 100;
  expect("backward_jump_runs_nothing", due_minutes(last, 90), {});
  expect("minute_after_backward_jump_does_not_repeat", due_minutes(last, 91), {});
  last = 100;
  expect("clock_replays_minutes_after_backward_jump_without_repeat",
         run_clock(last, {90, 91, 92, 99, 100, 101, 102}), {101, 102});

  last = 100;
  expect("backward_jump_then_forward_jump_keeps_catch_up",
         run_clock(last, {90, 91, 100, 103}), {101, 102, 103});

  return failed ? 1 : 0;
}
