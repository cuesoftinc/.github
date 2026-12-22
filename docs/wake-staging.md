# Wake a staging project

Staging databases and caches stop outside office hours (weekdays 08:00-21:00 Africa/Lagos, cuesoft-iac#772). Each has a Cloud Scheduler job `<resource>-office-start` in `us-central1`. A release at night would deploy against a stopped Cloud SQL instance or Valkey VM and fail ("required Redis dependency unavailable").

[`wake-staging`](../.github/actions/wake-staging/action.yml) is a composite action. It runs every `*-office-start` job in the project, then reads each job's target and waits: for Cloud SQL until the instance is `RUNNABLE` with activation policy `ALWAYS` and has no operation still running (the start's update operation can run for minutes after the instance reports `RUNNABLE`); for a VM until it is `RUNNING`, plus 60 s for the service on it. It polls every 10 s, fails with an `::error::` after 15 minutes, and wraps every `gcloud` call in `timeout 120`. A project with no such job (a production-style or sandbox project) is a no-op, and running it while everything is up changes nothing. The 21:00 stop is untouched.

## Using it

Call it after the job signs in and before it deploys:

```yaml
      - uses: google-github-actions/auth@v3
        with: ...
      - uses: cuesoftinc/.github/.github/actions/wake-staging@v1
        with:
          project: ${{ vars.GCP_PROJECT_ID }}
      - name: Deploy ...
```

The environment's service account needs `cloudscheduler.jobs.list`, `.get` and `.run`, `cloudsql.instances.get` (which covers listing operations) and `compute.instances.get` in the project, and nothing that starts a resource directly. `gcloud` is the runner's.

For a push-triggered App Hosting staging, where no workflow of ours runs before the rollout, use [`wake-staging-db.yml`](wake-staging-db.md).

## Checks

`tests/wake/run.sh` (run by CI) runs the action's script against a fake `gcloud`: no jobs, a Cloud SQL and a VM job, and a resource that never comes up. It also fails if a `gcloud` call loses its `timeout 120` or the wait loses its deadline.
