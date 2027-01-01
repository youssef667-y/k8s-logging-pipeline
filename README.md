# Kubernetes Logging Pipeline

Collects logs from apps running on several Kubernetes nodes, stores them cheaply in Amazon S3, and makes them searchable in Grafana.

![Grafana dashboard showing an error spike in the payment app](docs/dashboard.png)

*I made `payment` fail on purpose. The spike shows which app broke and when, and the panel below shows the error lines.*

## How it works

```mermaid
flowchart LR
  subgraph node["Each worker node"]
    app["checkout and payment pods"] -->|stdout| files["Log files on the node"]
    files --> alloy["Alloy"]
  end
  alloy -->|push| loki["Loki"]
  loki -->|store| s3[("Amazon S3")]
  grafana["Grafana"] -->|query| loki
```

1. Two small test apps print about 5 log lines per second per pod, and 1 in 20 is an error.
2. **Alloy** runs once on every node. It reads the log files and adds labels: app, pod, node and level.
3. **Loki** groups the lines into compressed chunks and saves them in **S3**.
4. **Grafana** searches the logs through Loki. The data source and the dashboard are loaded from files, so they survive a restart.
5. **Alerts** go from Grafana to my email through **Amazon SNS** when logs stop arriving, Loki is unreachable, or an app logs too many errors.

Each log line has a counter (`seq`), so a gap in the numbers shows exactly which logs were lost.

## What I broke, and what was lost

Each test ran three times. Details are in [RESULTS.md](RESULTS.md).

| Test | Lines lost per run |
|---|---|
| Delete an app pod | 0 |
| Delete Alloy | 0 |
| Stop Loki for 2 minutes | 0 |
| Stop Loki for 10 minutes | 22 to 24 |

After several minutes of retries, Alloy drops the batch it's trying to send. Everything else waits in the log files on the node and arrives late.

## Why these choices

| Choice | Reason |
|---|---|
| Loki, not Elasticsearch | It indexes only labels, not every word, so it's lighter and cheaper to run |
| Alloy as a DaemonSet, not a sidecar | One collector per node instead of one per pod, and the apps don't change |
| S3 for storage | Logs don't depend on the cluster's disks |
| Plain manifests, not Helm | I wanted to understand every line |

## Run it

You need Windows with PowerShell, Docker Desktop, minikube, kubectl and an AWS account.

**1. In AWS,** create a private S3 bucket and an IAM user that can only use that bucket (`s3:ListBucket`, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`). Put your bucket name and region in `k8s/30-loki-config.yaml`.

**2. For the alerts,** create an SNS topic, subscribe your email to it, and create a second IAM user that can only use that topic (`sns:Publish`, `sns:GetTopicAttributes`). If you use another region, change it in `k8s/43-grafana-alerts.yaml`.

**3. Create three secret files** in `k8s/secrets/`. Git ignores this folder, and Kustomize turns the files into Kubernetes Secrets.

`k8s/secrets/grafana-admin.env`:
```
GRAFANA_ADMIN_PASSWORD=<choose a password>
```
`k8s/secrets/loki-s3.env`:
```
AWS_ACCESS_KEY_ID=<key>
AWS_SECRET_ACCESS_KEY=<secret>
```
`k8s/secrets/grafana-sns.env`:
```
AWS_ACCESS_KEY_ID=<key of the second user>
AWS_SECRET_ACCESS_KEY=<secret of the second user>
SNS_TOPIC_ARN=<topic ARN>
```

**4. Create the cluster, deploy everything and open Grafana:**

```powershell
.\scripts\up.ps1
kubectl --context logs -n logging port-forward svc/grafana 3000:3000
```

The script starts a 3-node cluster, applies everything, waits for the pods, and checks that logs reach Loki. The first run downloads the images, so it can take 30 minutes on a slow connection.

Go to http://localhost:3000, log in as `admin`, and open the **Shop logs** dashboard.

**5. Cause a spike,** then stop it:

```powershell
kubectl --context logs -n shop set env deployment/payment ERROR_EVERY=2
kubectl --context logs -n shop set env deployment/payment ERROR_EVERY-
```

**Clean up:** run `minikube delete -p logs`, then delete the bucket, the SNS topic and both IAM users in AWS.

## What broke along the way

- **Alloy missed old logs.** Kubernetes had already rotated one log file before Alloy started, and Alloy only reads the current one. About 97,000 lines from each `checkout` pod never reached Loki.
- **Loki refused old lines.** Without the `filename` label, a pod's old and new log files were mixed into one stream, and Loki rejected lines that were too far behind. Keeping the label fixed it.

## What's next

- Test losing a whole node, and losing access to S3
- Fix the loss in the 10-minute outage and measure again

This is a learning project. It runs a single Loki, so it isn't ready for production.
