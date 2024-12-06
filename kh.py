import subprocess
def spawn_processes():
  base_command = "./octez-dsn-node keyholder --index {}"
  processes = []
  for index in range(7): # Iterate from 0 to 5
    command = base_command.format(index)
    print(f"Starting: {command}")
    # Start the process without blocking
    process = subprocess.Popen(command, shell=True)
    processes.append(process)
  print("All processes started. Use Ctrl+C to terminate the script.")
  try:
    # Wait for all processes to complete
    for process in processes:
      process.wait()
  except KeyboardInterrupt:
    print("\nTerminating all processes...")
    # Terminate all processes on interruption
    for process in processes:
      process.terminate()
    print("Processes terminated.")
if __name__ == "__main__":
  spawn_processes()
