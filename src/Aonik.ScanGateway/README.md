# Development-only on-demand worker and shared scanner preview

This change provides bounded worker execution and an authenticated scanner gateway. It is not a deployment recipe or approval to scale the existing worker to zero. Normal worker/Quartz scheduling and local ClamAV remain the defaults. No cloud resources or new application registrations are created by this change.

## Worker preview

Use only with isolated test data and Development/dev environment. The default WorkerExecution:Mode is Continuous. The preview modes are OutboxDrain and PublicationMaintenance, with WorkerExecution:MaxBatches (1-1000, default 20) and WorkerExecution:TimeoutSeconds (1-3600, default 120). A finite execution returns 0 when the selected operation completes, 2 when its bounded budget is exhausted, and 1 on failure/shutdown. A quiescent outbox only means no row was eligible at the time of inspection, not that future retries or leased rows do not exist. The lease/retry and tenant ownership rules are unchanged.

Before any idle-to-zero deployment:
- Retain SQL transactional outbox authority. An after-commit wake hint needs periodic reconciliation for missed hints, future retry times, expired leases and startup failure. Exercise duplicate wake and overlapping executions against isolated relational data.
- Provide an independent, durable owner for every required Quartz schedule, job commands, financial sync, work-item dispatch, AI cost guard and cleanup; test schedule/misfire recovery and cost-guard latency when the worker is idle.
- Confirm an outbox handler's required dependencies in the finite host, idempotency, timeout and retry behaviour. Observe process exit and pending-work recovery; prove shutdown doesn't drop leased work.
- Only after those gates pass, qualify an opt-in development job deployment, measure cold start, reliability and actual cost against continuous execution, and separately review the production boundary. Until then keep the existing worker running.

## Shared scan preview

The API and worker default to the existing local ClamAV scanner. Explicit Remote mode requires ClamAv:RemoteEndpoint (HTTPS origin /v1/scan) and ClamAv:RemoteAudienceClientId (scanner app registration client ID). The client uses managed identity; no client secret is needed. The gateway requires its own explicitly configured Scanner:TenantId, Scanner:AudienceClientId and Scanner:AllowedCallerObjectIds (service principal object IDs). Assign only the app-only Scan.Execute role to the intended managed identities, configure v2 tokens, reject delegated tokens, and require validated issuer/audience/signature/expiry. Scanner DNS must resolve exclusively to private addresses, with normal TLS certificate verification. A raw clamd socket must remain local to the gateway.

Scan requests are limited to 10 MiB, bounded by a request timeout and small concurrency cap. An authenticated 204 means clean, 422 means unsafe, and other outcomes (including stale signatures, overload and unavailable scanner) cannot permit the file. The gateway does not persist submitted content. The scanner image must use UTC, verified signature-update behaviour, compatible clamd version responses, and a private localhost socket.

Before removing either local scanner sidecar, qualify the real image, cold/warm HTTPS ingress, identity role assignment, DNS and TLS, EICAR rejection, clean uploads, stale-signature rejection, cold-start timeouts/retries, concurrency and log redaction. Never expose raw clamd or the gateway publicly. Measure actual idle cost and latency. Roll back to the local scanner if any safety or availability check fails. Keep the existing sidecars and security settings unchanged through qualification.
