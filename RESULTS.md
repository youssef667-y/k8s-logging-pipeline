# Failure test results

Each log line has a counter (`seq`), so I can count exactly how many lines are lost when something breaks. Each test is run three times.

- **Lost in the middle** = highest `seq` in Loki minus the number of lines in Loki
- **Lost at the end** = last `seq` the app printed minus the highest `seq` in Loki

| Test | My guess | Run 1 | Run 2 | Run 3 | Why it happened |
|---|---|---|---|---|---|
| A: delete an app pod | | 0 lost of 13,062 | 0 lost of 1,511 | 0 lost of 14,382 | The app prints only 5 lines per second, and Alloy kept reading its file for 2 to 7 seconds after the last line, so it got everything |
| B: delete Alloy | Nothing lost: the lines stay in the files, and the new Alloy reads them | 0 lost of 770 | 0 lost of 971 | 0 lost of 970 | Alloy saves how far it read each file on the node's disk, not in the pod. The new pod continued from there, and no line arrived twice |
| C: stop Loki for 2 minutes | | 0 lost of 14,314 | 0 lost of 14,297 | 0 lost of 14,537 | Alloy kept the lines and tried again until Loki was back. It caught up 1 to 3 minutes later |
| D: stop Loki for 10 minutes | | 22 lost of 23,848 | 24 lost of 23,720 | 22 lost of 16,288 | After about 6 to 8 minutes of retries, Alloy dropped the one small batch it was trying to send on each node. Everything after it was still in the files on the node, so it arrived late |
| E: kill a node, then bring it back | | | | | |
| F: block Loki's access to S3 | | | | | |
