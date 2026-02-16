# Emitting custom alerts

This how-to guide explains how to emit custom alerts with the Alert Bot.

All `/alert` commands from this guide are to be entered in Slack.
In particular you can get help on any command with `/alert help`.

## Configure a new alert

### Choose an Alert ID

#### Special case: GitLab webhooks

If your alert is about a GitLab pipeline failing, its Alert ID
must be of the form `pipeline_type.pipeline.failed`,
where `pipeline_type` is extracted from
the brackets at the beginning of the pipeline name.

You can see all already-configured Alert IDs related to pipeline failures with:

    /alert list *.pipeline.failed

#### Other cases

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

By default, the cooldown of newly created Alert IDs is one day.
This is a rather short cooldown for most alerts;
it is too short to combat alert fatigue effectively,
and should thus only be used for the most critical alerts.
It is only the default so that if one configures a critical alert
and forgets to configure the cooldown, one will not miss too many critical alerts.

You can have a look at the configuration of existing Alert IDs with:

    /alert list-config

If your alert is not critical, a good starting point is to choose a one month cooldown.
While this may seem long, remember that after an alert as fixed,
it can be re-emitted immediately.
In theory, the cooldown thus only prevents alerts from being posted if nobody had a look
at the previous alert. If nobody had a look at an alert yet, posting it again
is more likely to create alert fatigue, than to actually cause someone to fix the alert.

With that in mind, to set the cooldown of your alert, use `/alert set_cooldown`.
For instance:

    /alert set_cooldown before_merging.pipeline.failed 1 month

### Subscribe to your Alert ID

Subscribing a channel or a user to an Alert ID causes the bot to post the alert
to this channel or as a direct message to this user when the alert occurs
(and is not on cooldown). By default, no channel and no user is subscribed to an Alert ID.

To subscribe the current channel to an Alert ID, use:

    /alert subscribe here

Before subscribing a heavily populated channel though,
you may want to test the alert by subscribing yourself:

    /alert subscribe me

To unsubscribe from an alert, use `/alert unsubscribe`.
Subscriptions can be added and removed at any time.

### Test your alert

To test your alert, use `/alert emit`.
For instance:

    /alert emit before_merging.pipeline.failed This is a test. Don't mind me.

Obviously this is not how one usually wants to emit alerts though.
The next section explains how to emit alerts from outside of Slack.

## Emitting your alert

### Special case: GitLab pipeline failures

The Alert Bot is already integrated with `tezos/tezos` via a GitLab webhook.
Everytime a pipeline fails, the Alert Bot triggers the Alert ID named
`pipeline_type.pipeline.failed`, where `pipeline_type` is extracted from
the brackets at the beginning of the pipeline name.
So you have nothing to do, provided the Alert ID you created matches the one
that the Alert Bot will automatically emit.

To integrate another repository with the Alert Bot:

- ask Romain Bardou on Slack for a secret token
- go to GitLab's Settings > Webhooks and click on "Add new webhook"
- set the URL to: `https://alertbot-sandbox.nomadic-labs.eu/gitlab`
- set the "Secret token" to the one that Romain gave you
- enable the "Pipeline events" trigger
- enable SSL verification

Note that GitLab pipeline failure alerts can still be emitted through other means,
e.g. via `/alert emit` or via the `/alert` endpoint (see below).

### Emitting alerts via HTTP POST requests

Any alert can be emitted via an HTTP POST request to the Alert Bot API.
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

#### Messages

The `text` field accepts structured messages, not just strings.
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
