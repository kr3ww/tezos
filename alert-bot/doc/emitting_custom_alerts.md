# Emitting custom alerts

This how-to guide explains how to emit custom alerts with the Alert Bot.

All `/alert` commands from this guide are to be entered in Slack.
In particular you can get help on any command with `/alert help`.

## Via HTTP POST to the /alert endpoint

As long as you can emit a custom HTTP POST request,
you can use this method to emit alerts.
This is the most flexible method.
Note that any alert can be emitted this way,
including alerts that are normally received via other means
such as GitLab or Alertmanager webhooks.

### Choose an Alert ID

To configure a new alert, you need to choose an Alert ID.
Alert IDs are used to group alerts together.
Alerts will not be posted on Slack if another alert
with the same Alert ID was already posted on Slack recently
and was not marked as fixed.

Alert IDs can contain letters, digits, and the symbols `._-`.
They should be short but clear.

One key point to consider is that one can filter on Alert IDs using glob expressions.
Grouping related Alert IDs with a common pattern is thus a good idea.
For instance, if all Alert IDs related to pipelines failing are of the form
`pipeline_type.pipeline.failed`, one can list them all with:

    /alert list *.pipeline.failed
    /alert list-config *.pipeline.failed

Have a look at existing Alert IDs for inspiration:

    /alert list-config

### Create your Alert ID

Use `/alert create` to create your Alert ID.
For instance, to create the Alert ID `before_merging.pipeline.failed`:

    /alert create before_merging.pipeline.failed

### Set the cooldown of your Alert ID

To prevent alert fatigue, alerts for a given Alert ID are silenced after they are emitted.
They are silenced until someone marks the last one as fixed,
or until a cooldown period passes.

By default, the cooldown of newly created Alert IDs is 30 days.
This value works well with the assumption that if nobody marks an alert as fixed,
it means the alert is not important.

With that in mind, to change the cooldown of your alert, use `/alert set_cooldown`.
For instance:

    /alert set_cooldown before_merging.pipeline.failed 1 month

### Test your new Alert ID

To test the Alert ID you have just created,
subscribe yourself or a channel to this Alert ID,
then emit the alert from Slack.
To subscribe yourself, use (replace `alert_id` with your Alert ID):

    /alert subscribe alert_id me

To subscribe the current channel, use:

    /alert subscribe alert_id here

To unsubscribe from an alert, use `/alert unsubscribe`.
Subscriptions can be added and removed at any time.

To emit your alert, use `/alert emit`.
For instance:

    /alert emit before_merging.pipeline.failed This is a test. Don't mind me.

Obviously this is not how one usually wants to emit alerts though.
The next section explains how to emit alerts from outside of Slack.

### Emit via HTTP POST to the /alert endpoint

First, ask Romain Bardou on Slack for a secret token.
Then, make a HTTP request:

- URL: `https://alertbot-sandbox.nomadic-labs.eu/alert`
- Method: `POST`
- Expected headers:
  - `Content-type: application/json`
  - `Authorization: Bearer TOKEN` (replace `TOKEN` with the secret token that Romain gave you)
- The body must be a JSON object with two fields:
  - `alert_id`: a string containing your Alert ID
  - `text`: a message that describes the problem

Here is an example with `curl`:

    curl -X POST -H 'Content-type: application/json' \
      -H "Authorization: Bearer $TOKEN" \
      -d '{"alert_id":"before_merging.pipeline.failed","text":"Something is wrong."}' \
      https://alertbot-sandbox.nomadic-labs.eu/alert

### Messages

The `text` field in the request body does not have to be a string.
A `MESSAGE` can be any of the following:

- a JSON string

- `{ "emoji": EMOJI }` where `EMOJI` is an emoji name, such as `wave::skin-tone-2`

- `{ "user": USER_ID }` where `USER_ID` is a Slack User ID
  (not to be confused with Slack usernames)

- `{ "channel": CHANNEL_ID }` where `CHANNEL_ID` is a Slack Channel ID
  (not to be confused with Slack channel names)

- `{ "url": URL, "text": TEXT }` where `URL` and `TEXT` are strings.
  Results in a link with text `TEXT`, pointing to `URL`.
  `TEXT` is optional

- `{ "color": COLOR }` where `COLOR` is the RGB hexadecimal code of a color
  (e.g. `FF0000` for red). This results in a colored square-ish icon

- `{ "code": MESSAGE }`: formats `MESSAGE` as code (monospace font)

- `{ "bold": MESSAGE }`: formats `MESSAGE` as bold

- `{ "italic": MESSAGE }`: formats `MESSAGE` as italic

- `{ "strike": MESSAGE }`: formats `MESSAGE` as strike-through

- `{ "header": TITLE }` where `TITLE` is a string: formats `TITLE` as a section header

- `{ "paragraph": MESSAGE }`: formats `MESSAGE` as a paragraph

- `{ "preformatted": MESSAGE }`: formats `MESSAGE` as a preformatted paragraph
  (i.e. with a monospace font, keeping whitespace as-is)

- `{ "quote": MESSAGE }`: formats `MESSAGE` as a quoted paragraph

- `{ "list": ITEMS }` where `ITEMS` is an array of `MESSAGE`s:
  makes an itemized list

- a JSON array where items are `MESSAGE`s results in the concatenation of those messages

- `null` is the same as `"null"`

- `false` is the same as `"false"`

- `true` is the same as `"true"`

- numbers are converted to strings, e.g. `123.4` is the same as `"123.4"`

Be mindful to only use formatting to make alerts easier to understand,
not to make them more verbose. For instance, links can be used to shorten the text
of URLs, and links are very useful to investigate alerts.
But itemized lists and headers can quickly result in alerts that take up a whole screen,
resulting in a lot of noise and thus increasing alert fatigue.

Here is an example of a request body where the message contains a link:

    {
      "alert_id": "before_merging.pipeline.failed",
      "text", [
        "Something is wrong ",
        { "text": "here", "url": "https://gitlab.com/tezos/tezos" },
        "."
      ]
    }

You can send it via `curl` as follows:

    curl -X POST -H 'Content-type: application/json' \
      -H "Authorization: Bearer $TOKEN" \
      -d '{"alert_id":"before_merging.pipeline.failed","text":["Something is wrong ",{"text":"here","url":"https://gitlab.com/tezos/tezos"},"."]}' \
      https://alertbot-sandbox.nomadic-labs.eu/alert

## Via a GitLab webhook

### For the tezos/tezos repository

The Alert Bot is already integrated with `tezos/tezos` via a GitLab webhook.
Everytime a pipeline fails, the Alert Bot triggers the Alert ID named
`pipeline_type.pipeline.failed`, where `pipeline_type` is extracted from
the brackets at the beginning of the pipeline name.

To find the Alert ID that corresponds to your pipeline, you can list all alerts
that match this pattern:

    /alert list-config *.pipeline.failed

You can then subscribe to this Alert ID with `/alert subscribe`.

If you want, you can create the Alert ID yourself
before the first pipeline failure occurs with `/alert create`.
Just make sure to use the right Alert ID.
This allows you to subscribe to alerts about a new pipeline type
before the Alert Bot even knows about this new pipeline,
i.e. before the alert is emitted for the first time.

### Other repositories

To integrate another repository with the Alert Bot:

- ask Romain Bardou on Slack for a secret token
- go to GitLab's Settings > Webhooks and click on "Add new webhook"
- set the URL to: `https://alertbot-sandbox.nomadic-labs.eu/gitlab`
- set the "Secret token" to the one that Romain gave you
- enable the "Pipeline events" trigger
- enable SSL verification

Also, make sure that the name of your pipelines starts with a pipeline type in brackets
(e.g. `[my_custom_pipeline]`).
After the webhook is created, the Alert Bot will automatically create new Alert IDs
named after the pipeline types, when the first alert occurs.

## Via Prometheus's Alertmanager

If you use Prometheus's
[Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/),
you can route alerts to the Alert Bot via a
[webhook receiver](https://prometheus.io/docs/alerting/latest/configuration/#webhook_config).

### Configure the receiver

First, ask Romain Bardou on Slack for a secret token.
Then configure your receiver using `webhook_configs` as follows:

- `url` should point to either:
  - `https://alertbot-sandbox.nomadic-labs.eu/alertmanager`
  - `https://alertbot-sandbox.nomadic-labs.eu/alertmanager/ALERT_ID` where `ALERT_ID`
    is an Alert ID of your choosing
- `http_config.authorization` should be set with:
  - `type` equal to `Bearer`
  - `credentials` equal to the secret token that Romain gave you

For instance, in the `alertmanager_receivers` section of the YAML configuration:

    - name: alert-bot
      webhook_configs:
        - url: https://alertbot-sandbox.nomadic-labs.eu/alert
          http_config:
            authorization:
              type: Bearer
              credentials: 123456789

You can then configure `routes` using this receiver.

### How the Alert ID is chosen

#### Setting the Alert ID manually

If you configured the receiver with an `url` equal to
`https://alertbot-sandbox.nomadic-labs.eu/alertmanager/ALERT_ID`,
the Alert ID of all alerts that are sent to this receiver will be `ALERT_ID`.

In that case, you need to create the Alert ID with `/alert create`.

#### Letting the Alert Bot compute the Alert ID from the group labels

If you configured the receiver with an `url` equal to
`https://alertbot-sandbox.nomadic-labs.eu/alertmanager`,
the Alert Bot will automatically create a new Alert ID for you,
from on the group labels that it receives from Alertmanager.

In that case, you can list the Alert IDs that the Alert Bot created for you with:

    /alert list-config am.*

The Alert Bot computes the Alert ID as follows:

- first, it sorts the group labels by label, alphanumerically
- then it sanitizes the values
- then it concatenate those values, separated by a period `.`
- it prefixes the result with `am.`

For instance, in the Alert Bot receives:

    "groupLabels": {
      "alertname": "InstanceDown",
      "tezos_network": "mainnet"
    }

The Alert ID will be `am.InstanceDown.mainnet`.

### How the text of the alert is chosen

The text of the alert is set to the `description` annotation of the alerts.
In addition, the Alert Bot adds the URLs that it finds in annotations as links
at the end of the message. It uses the names of the annotations as the text for the links
(minus the `_url` suffix if any).

For instance, with the following annotations:

    "dashboard": "https://grafana.something/d/123",
    "description": "Something looks wrong.",
    "pagerduty_url": "https://pagerduty.something/service-directory/P01234",
    "runbook_url": "https://runbook.something/something_looks_wrong",
    "summary": "Something is wrong."

and assuming the Alert ID is `am.InstanceDown.mainnet`,
the text of the message will look like this:

> **Alert** (_am.InstanceDown.mainnet_): Something looks wrong. See [dashboard](https://grafana.something/d/123), [pagerduty](https://pagerduty.something/service-directory/P01234) and [runbook](https://runbook.something/something_looks_wrong)
