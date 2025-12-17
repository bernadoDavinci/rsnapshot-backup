#!/usr/bin/env bash

# This script iterates over all .conf files in the 'tasks' directory,
# updates the symlink /opt/backup/tasks.conf to point to the current file,
# and calls runBackup.sh for each file, passing the filename without the .conf extension.

TASKS_DIR="/opt/backup/tasks"
LINK="/opt/backup/tasks.conf"
RUNBACKUP="/opt/backup/runBackup.sh"

if [ ! -d "$TASKS_DIR" ]; then
	TASKS_DIR="./tasks"
fi

if [ ! -d "$TASKS_DIR" ]; then
	echo "No 'tasks' directory found (expected /opt/backup/tasks or ./tasks)." >&2
	exit 1
fi

echo "Tasks directory: $TASKS_DIR"
echo "Using runBackup script: $RUNBACKUP"

shopt -s nullglob
for conf in "$TASKS_DIR"/*.conf; do
	# Ensure it's a regular file
	if [ ! -f "$conf" ]; then
		continue
	fi

	base=$(basename "$conf" .conf)

	echo -e "\n-- Processing: $conf (name: $base) --"
	echo "Setting symlink: $LINK -> $conf"
	# Link the current configuration file
	ln -sf "$conf" "$LINK"

	if ! "$RUNBACKUP" "$base"; then
		rc=$?
		echo "Backup for '$base' failed with exit code $rc" >&2
		# continue with next .conf file
	else
		echo "Backup for '$base' succeeded."
	fi
done

# Remove the symlink to the tasks file if it exists
if [ -L "$LINK" ]; then
	rm -f "$LINK"
	echo "Removed symlink: $LINK"
fi

chmod go+rx /mnt/backupA/*
