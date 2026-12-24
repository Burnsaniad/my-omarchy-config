#!/bin/bash

# Prints the sleep, wake and battery readings Sleep Doctor compares, one
# "path:value" a line. Read-only, no root. grep reads them all in one process
# and passes over the files this machine doesn't have. Battery serial numbers
# are left out on purpose.

LC_ALL=C exec grep -sHa '' \
  /proc/uptime /proc/sys/kernel/random/boot_id /proc/interrupts /proc/acpi/button/lid/*/state \
  /sys/power/{mem_sleep,pm_wakeup_irq} \
  /sys/power/suspend_stats/{success,fail,last_failed_dev,last_failed_step,last_hw_sleep,total_hw_sleep,max_hw_sleep} \
  /sys/class/power_supply/*/{type,scope,present,online,status,capacity,voltage_min_design} \
  /sys/class/power_supply/*/{energy,charge}_{now,full,full_design} \
  /sys/class/wakeup/*/{name,event_count,last_change_ms} \
  /sys/class/wakeup/*/device/{type,class,name,product,manufacturer}
