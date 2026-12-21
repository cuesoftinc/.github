# Wake the staging database

Three staging Cloud SQL instances stop outside office hours (weekdays 08:00–21:00 Africa/Lagos, cuesoft-iac#772): `ayoni-stg-pg`, `swaves-stg-pg` and `irealty-stg-pg`. A merge at night would roll staging out against a stopped database, and every production release that waits for that staging rollout would wait too.

[`wake-staging-db.yml`](../.github/workflows/wake-staging-db.yml) runs the instance's `<instance>-office-start` Scheduler job and waits until it is `RUNNABLE` and `ALWAYS`. With `apphosting-backend` set it then waits for App Hosting's own rollout of the commit and, if that failed while the database was down, rolls the same build out again. The 21:00 stop job turns the instance off again that evening.

## Using it

A push-triggered staging deploy needs the job before its deploy:

```yaml
jobs:
  wake:
    uses: cuesoftinc/.github/.github/workflows/wake-staging-db.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      project: swaves-website-staging
      instance: swaves-stg-pg
      environment: Staging
    secrets: inherit

  deploy:
    needs: wake
```

For App Hosting (iRealty), call it on every push to main with `apphosting-backend` set; it settles the automatic rollout:

```yaml
    with:
      project: irealty-website-staging
      instance: irealty-stg-pg
      environment: Staging
      apphosting-backend: <staging backend id>
```

The environment's `GCP_WORKLOAD_IDENTITY_PROVIDER` and `GCP_SERVICE_ACCOUNT` sign in as an account holding `officeHoursWaker` (and, for App Hosting, `stagingRolloutRetry`) on the staging project only. The job touches staging only, so the calling job opts out of the release guard lint with `# release-guard: exempt-job wake staging database only`.
