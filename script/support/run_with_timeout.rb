#!/usr/bin/env ruby
# frozen_string_literal: true

def fail_usage(message)
  warn "bounded command: #{message}"
  exit 2
end

fail_usage("usage: run_with_timeout.rb <positive-seconds> <command> [arguments...]") if ARGV.length < 2
begin
  timeout_seconds = Integer(ARGV.shift, 10)
rescue ArgumentError, TypeError
  fail_usage("timeout must be an integer")
end
fail_usage("timeout must be positive") unless timeout_seconds.positive?

command = ARGV.dup
pid = Process.spawn(*command, pgroup: true)
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout_seconds
status = nil

loop do
  waited = Process.waitpid(pid, Process::WNOHANG)
  if waited
    status = $?
    break
  end
  if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    warn "bounded command timed out after #{timeout_seconds}s: #{command.first}"
    begin
      Process.kill("TERM", -pid)
    rescue Errno::ESRCH
      # The process group already exited.
    end
    termination_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
    loop do
      waited = Process.waitpid(pid, Process::WNOHANG)
      break if waited
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= termination_deadline
      sleep 0.05
    end
    begin
      Process.kill("KILL", -pid)
    rescue Errno::ESRCH
      # The process group exited during the grace period.
    end
    unless waited
      Process.waitpid(pid)
    end
    exit 124
  end
  sleep 0.05
end

if status.exited?
  exit status.exitstatus
elsif status.signaled?
  exit 128 + status.termsig
else
  exit 1
end
