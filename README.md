# discourse-pm-reply-only

Two halves of one policy: **reply-by-email belongs to private messages**.

**Inbound.** Email replies to public topics are rejected; the sender gets Discourse's
standard notice. PM replies post normally. `reply_by_email_enabled` is a global
Discourse setting with no PM-vs-topic split; this plugin adds that split by guarding
`Email::Receiver#process_destination`.

**Outbound.** Notifications about public topics say so before the reader writes back:

- an amber banner at the top of the email body, HTML and plain text
- the subject reads `Saturday FORUM: ...` for the addresses in `LOUD_RECIPIENTS`
  and `Saturday Forum: ...` for everyone else
- the closing line says "Visit Topic to respond" instead of inviting an email reply
  the inbound guard would refuse

The banner and subject are applied on `before_email_send`, after Discourse has
finished styling and immediately before delivery. That is deliberate: email templates
are global with no PM-vs-topic split, and Discourse's markdown pipeline strips
styling, so neither the color nor the per-recipient subject can live in a
translation override.

Pairs with the `forum-reply-ingest` Cloudflare Email Worker (inbound pipe) in the
`sweb` repo. Saturday Inc internal infra.

## Deploying a change

The plugin is cloned into the container by `hooks: after_code` in the VM's
`containers/app.yml`, so pushing to `main` is what makes a change durable. To pick it
up on the running forum without the ~5-10 minute `./launcher rebuild app` downtime:

    gcloud compute ssh discourse-forum --zone us-central1-a --project fuel-app-prod \
      --tunnel-through-iap --command \
      "sudo docker exec app bash -c 'cd /var/www/discourse/plugins/discourse-pm-reply-only && git pull' \
       && sudo docker exec app sv restart unicorn"

Ruby plugin code loads at boot, so the unicorn restart is what actually applies it.
Confirm with `/admin/plugins.json`, which reports the loaded commit hash.
