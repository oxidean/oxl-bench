# extra/aws — first-cut AWS service SDKs

Shared SigV4 core plus SNS, SQS, and DynamoDB clients. Every call is
blocking; the transport funnels through one `aws.Transport`
interface so tests (and exotic runtimes) can substitute their own
carrier without a socket. Offline emulator endpoints (LocalStack,
floci, …) work verbatim via `cfg.endpoint`.

```oxl
import "github.com/oxidean/oxl/extra/aws"
import "github.com/oxidean/oxl/extra/aws/sqs"

cfg := aws.new_config("us-east-1")
cfg.endpoint = "http://localhost:4566"   // emulator; omit for real AWS
[cl, e] = sqs.new_client(cfg)            // creds: static cfg > env > shared file
if e != nil { exit(errors.msg(e)) }
[qurl, qe] = cl.create_queue("jobs", mkslice(aws.Pair, 0))
```

## Packages

- `extra/aws` — `Config` (region, endpoint override, `retries`,
  `timeout_ms`), `Credentials` + chain (`resolve_with` takes an
  injected `fn(str) -> str` getenv for testability), `Sess` +
  `new_session`/`new_session_cred`, SigV4 signing
  (`sign_headers`, `canonical_request`, `signing_key`), query-protocol
  helpers (`form_encode`, `query_error`), `AwsError` +
  `as_aws_error`, retry/backoff (`backoff_ms`, `jitter_ms`), and the
  `Transport` interface (`susp do`) with `HttpT` over
  `std/net/http` `Client.do`.
- `extra/aws/sns` — `new_client`/`new_sess`, `create_topic`,
  `publish`, `subscribe`, `list_subscriptions_by_topic` (paged).
- `extra/aws/sqs` — `create_queue`, `send_message`,
  `receive_message`, `delete_message`, `get_queue_attributes`.
- `extra/aws/dynamodb` — JSON 1.0 protocol (`x-amz-target`,
  `application/x-amz-json-1.0`): `create_table` (incl. GSIs),
  `put_item`, `put_item_cond`, `get_item`, `update_item`,
  `delete_item`, `query` (pages via `Items.last_key` /
  `has_more`). `attrv` covers the nine `AttrV` kinds both directions
  (`av_marshal`/`av_unmarshal`, `item_to_json`/`item_from_json`,
  `av_keyed` for key maps).

## Errors

Failures box `aws.AwsError` (`service`, `code`, `message`, `status`,
`request_id`); `errors.msg(err)` still prints
`"<service>: <code>: <message>"`. Extract the typed payload:

```oxl
ae := new(aws.AwsError)
if aws.as_aws_error(e, ae) && ae.code == "ConditionalCheckFailedException" { ... }
```

## Deliberately deferred

REST/`rest-json` protocols (S3, Lambda, Lambda URLs), IAM/STS/SSO
credential providers, presigned URLs, streaming/payload signings
(`x-amz-content-sha256` variants), and non-default auth schemes.
SigV4 signs the full payload only; `Unsigned-Payload` is not emitted.

## Testing

`tests/extra_aws.oxl` is fully offline — `Sess.t` accepts a capture
transport that records requests and scripts responses, so SigV4
vectors (AWS post-vanilla suite shape), credential precedence, wire
shapes, error decode, and retry counting are all exercised without an
emulator.
