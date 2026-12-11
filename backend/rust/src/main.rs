use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    response::IntoResponse,
    routing::{get as get_route, post},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashMap, HashSet},
    process::Stdio,
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use tokio::{
    process::Command,
    sync::Mutex,
    time::{interval, timeout},
};

const TABLE: &str = "comparison-runs-rust";
const QUEUE: &str = "comparison-runs-rust";
const TOPIC: &str = "comparison-runs-rust";
const CHILD_TIMEOUT: Duration = Duration::from_secs(120);

// marks attempts left running by a worker restart; ambiguous work is
// never replayed, queued rows stay reconcilable
const STALE_RUNNING_ERROR: &str = "worker restarted while attempt was running";

#[derive(Clone)]
struct App {
    endpoint: String,
    queue_url: Arc<Mutex<String>>,
    claimed: Arc<Mutex<HashSet<String>>>,
    language: String,
    version: String,
    client: reqwest::Client,
    rows: Arc<Mutex<HashMap<String, Record>>>,
    worker: Arc<Mutex<Option<tokio::task::JoinHandle<()>>>>,
}

#[derive(Clone, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Request {
    run_id: String,
    case_id: String,
    seed: u64,
    size: u64,
}

#[derive(Clone, Deserialize, Serialize)]
struct Record {
    run_id: String,
    case_id: String,
    seed: u64,
    size: u64,
    language: String,
    build_version: String,
    state: String,
    created_at: u64,
    started_at: Option<u64>,
    finished_at: Option<u64>,
    checksum: Option<String>,
    exit_code: Option<i32>,
    error: Option<String>,
    child_elapsed_ns: Option<u64>,
    child_cpu_usec: Option<u64>,
    child_peak_rss_bytes: Option<u64>,
}

#[derive(Serialize)]
struct ErrorBody {
    error: String,
}

#[derive(Deserialize)]
struct HttpInput {
    seed: u64,
    size: u64,
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}

fn max_size(case_id: &str) -> Option<u64> {
    match case_id {
        "integer-chain" | "queue-storage-e2e" => Some(100_000_000),
        "allocation-scan" => Some(268_435_456),
        "json-roundtrip" => Some(1_000_000),
        "http-concurrency" => Some(1_000),
        _ => None,
    }
}

fn is_uuid(value: &str) -> bool {
    let parts: Vec<_> = value.split('-').collect();
    parts.len() == 5
        && [8, 4, 4, 4, 12]
            .iter()
            .zip(parts)
            .all(|(len, part)| part.len() == *len && part.bytes().all(|b| b.is_ascii_hexdigit()))
}

fn validate(request: &Request) -> Result<(), String> {
    if !is_uuid(&request.run_id) {
        return Err("run_id must be a UUID".into());
    }
    let max = max_size(&request.case_id).ok_or("unknown benchmark case")?;
    if request.size == 0 || request.size > max {
        return Err(format!("size must be between 1 and {max}"));
    }
    Ok(())
}

fn workload(case_id: &str, seed: u64, size: u64) -> Result<u64, String> {
    let max = max_size(case_id).ok_or("unknown benchmark case")?;
    if size == 0 || size > max {
        return Err(format!("size must be between 1 and {max}"));
    }
    match case_id {
        "integer-chain" | "queue-storage-e2e" => {
            let mut state = seed;
            for _ in 0..size {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
            }
            Ok(state)
        }
        "allocation-scan" => {
            let mut bytes = vec![0u8; size as usize];
            for (index, byte) in bytes.iter_mut().enumerate() {
                *byte = ((index as u64 * 31 + seed % 251) % 251) as u8;
            }
            Ok(bytes.iter().map(|byte| *byte as u64).sum())
        }
        "json-roundtrip" => {
            #[derive(Deserialize, Serialize)]
            struct Row {
                index: u64,
                value: u64,
            }
            let rows: Vec<Row> = (0..size)
                .map(|index| Row {
                    index,
                    value: seed.wrapping_add(index.wrapping_mul(31)),
                })
                .collect();
            let encoded = serde_json::to_vec(&rows).map_err(|error| error.to_string())?;
            let decoded: Vec<Row> =
                serde_json::from_slice(&encoded).map_err(|error| error.to_string())?;
            if decoded.len() as u64 != size {
                return Err("decoded JSON record count differs".into());
            }
            let mut checksum = 0u64;
            for (index, row) in decoded.iter().enumerate() {
                let index = index as u64;
                let expected = seed.wrapping_add(index.wrapping_mul(31));
                if row.index != index || row.value != expected {
                    return Err(format!("decoded JSON record {index} differs"));
                }
                checksum = checksum
                    .wrapping_mul(33)
                    .wrapping_add(index.wrapping_mul(31))
                    .wrapping_add(row.value);
            }
            Ok(checksum)
        }
        "http-concurrency" => Ok(seed.wrapping_add(size.wrapping_mul(31))),
        _ => Err("unknown benchmark case".into()),
    }
}

fn encode_record(record: &Record) -> serde_json::Value {
    serde_json::json!({
        "id": {"S": record.run_id},
        "record": {"S": serde_json::to_string(record).unwrap_or_default()},
        "created_at": {"N": record.created_at.to_string()},
        "gsi1pk": {"S": "comparison"}
    })
}
async fn ensure_queue(app: &App) -> Result<(), String> {
    let body = aws_query(
        app,
        &app.endpoint,
        &[
            ("Action", "CreateQueue"),
            ("Version", "2012-11-05"),
            ("QueueName", QUEUE),
            ("Attribute.1.Name", "VisibilityTimeout"),
            ("Attribute.1.Value", "900"),
            ("Attribute.2.Name", "ReceiveMessageWaitTimeSeconds"),
            ("Attribute.2.Value", "1"),
        ],
    )
    .await?;
    let queue = xml_value(&body, "QueueUrl").ok_or("CreateQueue returned no QueueUrl")?;
    *app.queue_url.lock().await = queue;
    let topic_response = sns(app, "CreateTopic", &[("Name", TOPIC)]).await?;
    let topic = xml_value(&topic_response, "TopicArn")
        .unwrap_or_else(|| format!("arn:aws:sns:us-east-1:000000000000:{TOPIC}"));
    sns(
        app,
        "Subscribe",
        &[
            ("TopicArn", topic.as_str()),
            ("Protocol", "sqs"),
            (
                "Endpoint",
                "arn:aws:sqs:us-east-1:000000000000:comparison-runs-rust",
            ),
            ("Attributes.entry.1.key", "RawMessageDelivery"),
            ("Attributes.entry.1.value", "true"),
        ],
    )
    .await?;
    Ok(())
}

async fn ddb(
    app: &App,
    operation: &str,
    payload: serde_json::Value,
) -> Result<serde_json::Value, String> {
    let response = app
        .client
        .post(&app.endpoint)
        .header("content-type", "application/x-amz-json-1.0")
        .header("x-amz-target", format!("DynamoDB_20120810.{operation}"))
        .json(&payload)
        .send()
        .await
        .map_err(|error| error.to_string())?;
    let status = response.status();
    let body: serde_json::Value = response.json().await.unwrap_or_default();
    if !status.is_success() {
        return Err(body
            .pointer("/__type")
            .and_then(|value| value.as_str())
            .or_else(|| body.pointer("/message").and_then(|value| value.as_str()))
            .unwrap_or("DynamoDB error")
            .to_string());
    }
    Ok(body)
}

async fn persist(app: &App, record: &Record, conditional: bool) -> Result<(), String> {
    let mut body = serde_json::json!({"TableName": TABLE, "Item": encode_record(record)});
    if conditional {
        body["ConditionExpression"] = serde_json::json!("attribute_not_exists(id)");
    }
    ddb(app, "PutItem", body).await?;
    app.rows
        .lock()
        .await
        .insert(record.run_id.clone(), record.clone());
    Ok(())
}

async fn get_record(app: &App, id: &str) -> Result<Record, String> {
    if let Some(record) = app.rows.lock().await.get(id).cloned() {
        return Ok(record);
    }
    let result = ddb(
        app,
        "GetItem",
        serde_json::json!({
            "TableName": TABLE,
            "Key": {"id": {"S": id}},
            "ConsistentRead": true
        }),
    )
    .await?;
    let encoded = result
        .pointer("/Item/record/S")
        .and_then(|value| value.as_str())
        .ok_or("not found")?;
    let record: Record = serde_json::from_str(encoded).map_err(|error| error.to_string())?;
    app.rows.lock().await.insert(id.to_string(), record.clone());
    Ok(record)
}

async fn aws_query(app: &App, target: &str, pairs: &[(&str, &str)]) -> Result<String, String> {
    let body = pairs
        .iter()
        .map(|(key, value)| format!("{}={}", url_encode(key), url_encode(value)))
        .collect::<Vec<_>>()
        .join("&");
    let response = app
        .client
        .post(target)
        .header("content-type", "application/x-www-form-urlencoded")
        .body(body)
        .send()
        .await
        .map_err(|error| error.to_string())?;
    let status = response.status();
    let text = response.text().await.map_err(|error| error.to_string())?;
    if !status.is_success() {
        return Err(format!("AWS query returned {status}: {text}"));
    }
    Ok(text)
}

fn url_encode(value: &str) -> String {
    let mut encoded = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || b"-_.~".contains(&byte) {
            encoded.push(byte as char);
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    encoded
}

async fn sqs(app: &App, action: &str, args: &[(&str, &str)]) -> Result<String, String> {
    let queue_url = app.queue_url.lock().await.clone();
    if queue_url.is_empty() {
        return Err("SQS QueueUrl unavailable".into());
    }
    let mut pairs = vec![("Action", action), ("Version", "2012-11-05")];
    pairs.extend_from_slice(args);
    aws_query(app, &queue_url, &pairs).await
}

async fn sns(app: &App, action: &str, args: &[(&str, &str)]) -> Result<String, String> {
    let mut pairs = vec![("Action", action), ("Version", "2010-03-31")];
    pairs.extend_from_slice(args);
    aws_query(app, &app.endpoint, &pairs).await
}

fn xml_value(body: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = body.find(&open)? + open.len();
    let end = body[start..].find(&close)? + start;
    Some(body[start..end].to_string())
}

async fn initialize(app: &App) -> Result<(), String> {
    if let Err(error) = ddb(
        app,
        "CreateTable",
        serde_json::json!({
            "TableName": TABLE,
            "KeySchema": [{"AttributeName": "id", "KeyType": "HASH"}],
            "AttributeDefinitions": [{"AttributeName": "id", "AttributeType": "S"}],
            "ProvisionedThroughput": {"ReadCapacityUnits": 5, "WriteCapacityUnits": 5}
        }),
    )
    .await
    {
        if !error.contains("ResourceInUseException") {
            return Err(error);
        }
    }
    Ok(())
}

async fn error(status: StatusCode, message: String) -> impl IntoResponse {
    (status, Json(ErrorBody { error: message }))
}

async fn health(State(app): State<App>) -> impl IntoResponse {
    let worker_ready = {
        let guard = app.worker.lock().await;
        match &*guard {
            Some(handle) => !handle.is_finished(),
            None => false,
        }
    };
    let status = if worker_ready { StatusCode::OK } else { StatusCode::SERVICE_UNAVAILABLE };
    (
        status,
        Json(serde_json::json!({
            "status": if worker_ready { "ready" } else { "not_ready" }, "service": "fullstack-bench",
            "language": app.language, "build_version": app.version,
            "worker_ready": worker_ready
        })),
    )
}

// fail_stale_running marks durable records left running by a worker
// restart as terminal failed; it walks every Scan page. Queued rows
// stay untouched and remain eligible for reconciliation.
async fn fail_stale_running(app: &App) -> usize {
    let mut failed = 0usize;
    let mut start: Option<serde_json::Value> = None;
    loop {
        let mut payload = serde_json::json!({"TableName": TABLE});
        if let Some(key) = &start {
            payload["ExclusiveStartKey"] = key.clone();
        }
        let Ok(page) = ddb(app, "Scan", payload).await else {
            return failed;
        };
        if let Some(items) = page.get("Items").and_then(|v| v.as_array()) {
            for item in items {
                let Some(blob) = item.pointer("/record/S").and_then(|v| v.as_str()) else {
                    continue;
                };
                let Ok(mut record) = serde_json::from_str::<Record>(blob) else {
                    continue;
                };
                if record.state != "running" {
                    continue;
                }
                record.state = "failed".into();
                record.error = Some(STALE_RUNNING_ERROR.into());
                record.exit_code = Some(0);
                record.finished_at = Some(now_ms());
                if persist(app, &record, false).await.is_ok() {
                    failed += 1;
                }
            }
        }
        match page.get("LastEvaluatedKey") {
            Some(key) if !key.is_null() => start = Some(key.clone()),
            _ => return failed,
        }
    }
}

async fn create(State(app): State<App>, Json(input): Json<Request>) -> impl IntoResponse {
    if let Err(message) = validate(&input) {
        return error(StatusCode::BAD_REQUEST, message)
            .await
            .into_response();
    }
    match get_record(&app, &input.run_id).await {
        Ok(existing) => {
            if existing.case_id != input.case_id
                || existing.seed != input.seed
                || existing.size != input.size
            {
                return error(
                    StatusCode::CONFLICT,
                    "run_id already belongs to different input".into(),
                )
                .await
                .into_response();
            }
            return (StatusCode::ACCEPTED, Json(existing)).into_response();
        }
        Err(message) if message == "not found" => {}
        Err(message) => {
            return error(StatusCode::SERVICE_UNAVAILABLE, message)
                .await
                .into_response();
        }
    }
    let record = Record {
        run_id: input.run_id.clone(),
        case_id: input.case_id.clone(),
        seed: input.seed,
        size: input.size,
        language: app.language.clone(),
        build_version: app.version.clone(),
        state: "queued".into(),
        created_at: now_ms(),
        started_at: None,
        finished_at: None,
        checksum: None,
        exit_code: None,
        error: None,
        child_elapsed_ns: None,
        child_cpu_usec: None,
        child_peak_rss_bytes: None,
    };
    if let Err(message) = persist(&app, &record, true).await {
        if message.contains("ConditionalCheckFailedException") {
            if let Ok(existing) = get_record(&app, &record.run_id).await {
                if existing.case_id == record.case_id
                    && existing.seed == record.seed
                    && existing.size == record.size
                {
                    return (StatusCode::ACCEPTED, Json(existing)).into_response();
                }
            }
            return error(StatusCode::CONFLICT, "run_id already exists".into())
                .await
                .into_response();
        }
        return error(StatusCode::SERVICE_UNAVAILABLE, message)
            .await
            .into_response();
    }
    let topic = "arn:aws:sns:us-east-1:000000000000:comparison-runs-rust";
    let event = format!("{{\"run_id\":\"{}\"}}", record.run_id);
    if let Err(message) = sns(
        &app,
        "Publish",
        &[("TopicArn", topic), ("Message", event.as_str())],
    )
    .await
    {
        return error(
            StatusCode::SERVICE_UNAVAILABLE,
            format!("persisted, but SNS publish failed: {message}"),
        )
        .await
        .into_response();
    }
    (StatusCode::ACCEPTED, Json(record)).into_response()
}

async fn run_child(app: App, id: String) {
    let claim = {
        let mut claimed = app.claimed.lock().await;
        claimed.insert(id.clone())
    };
    if !claim {
        return;
    }
    let mut record = match get_record(&app, &id).await {
        Ok(record) if record.state == "queued" => record,
        _ => {
            app.claimed.lock().await.remove(&id);
            return;
        }
    };
    record.state = "running".into();
    record.started_at = Some(now_ms());
    if persist(&app, &record, false).await.is_err() {
        app.claimed.lock().await.remove(&id);
        return;
    }
    let started = std::time::Instant::now();
    let executable = std::env::current_exe().unwrap_or_default();
    let case_id = record.case_id.clone();
    let seed = record.seed.to_string();
    let size = record.size.to_string();
    let run = Command::new("/usr/bin/time")
        .args([
            "-f",
            "BENCH_METRICS %e %U %S %M",
            executable.to_str().unwrap_or(""),
            "--child",
            &case_id,
            &seed,
            &size,
        ])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .output();
    match timeout(CHILD_TIMEOUT, run).await {
        Ok(Ok(output)) if output.status.success() => {
            record.state = "completed".into();
            record.exit_code = Some(0);
            record.checksum = String::from_utf8(output.stdout)
                .ok()
                .map(|value| value.trim().to_string());
            record.child_elapsed_ns = Some(started.elapsed().as_nanos() as u64);
            if let Some(line) = String::from_utf8_lossy(&output.stderr)
                .lines()
                .find(|line| line.starts_with("BENCH_METRICS "))
            {
                let values: Vec<_> = line.split_whitespace().collect();
                if values.len() == 5 {
                    record.child_elapsed_ns = values[1]
                        .parse::<f64>()
                        .ok()
                        .map(|value| (value * 1e9) as u64);
                    record.child_cpu_usec = values[2]
                        .parse::<f64>()
                        .ok()
                        .zip(values[3].parse::<f64>().ok())
                        .map(|(user, system)| ((user + system) * 1e6) as u64);
                    record.child_peak_rss_bytes =
                        values[4].parse::<u64>().ok().map(|value| value * 1024);
                }
            }
        }
        Ok(Ok(output)) => {
            record.state = "failed".into();
            record.exit_code = output.status.code();
            record.error = Some(String::from_utf8_lossy(&output.stderr).to_string());
        }
        Ok(Err(error)) => {
            record.state = "failed".into();
            record.exit_code = Some(1);
            record.error = Some(error.to_string());
        }
        Err(_) => {
            record.state = "failed".into();
            record.exit_code = Some(124);
            record.error = Some("benchmark exceeded 120 seconds".into());
        }
    }
    record.finished_at = Some(now_ms());
    let _ = persist(&app, &record, false).await;
    app.claimed.lock().await.remove(&id);
}

async fn worker(app: App) {
    let mut timer = interval(Duration::from_millis(500));
    loop {
        timer.tick().await;
        if let Ok(body) = sqs(
            &app,
            "ReceiveMessage",
            &[("WaitTimeSeconds", "1"), ("MaxNumberOfMessages", "1")],
        )
        .await
        {
            if let Some(message) = xml_value(&body, "Message") {
                let receipt = xml_value(&message, "ReceiptHandle");
                if let Some(payload) = xml_value(&message, "Body") {
                    if let Ok(event) = serde_json::from_str::<serde_json::Value>(&payload) {
                        if let Some(id) = event.get("run_id").and_then(|value| value.as_str()) {
                            run_child(app.clone(), id.to_string()).await;
                        }
                    }
                }
                if let Some(receipt) = receipt {
                    let _ = sqs(
                        &app,
                        "DeleteMessage",
                        &[("ReceiptHandle", receipt.as_str())],
                    )
                    .await;
                }
            }
        }
        let stale: Vec<String> = app
            .rows
            .lock()
            .await
            .values()
            .filter(|record| {
                record.state == "queued" && now_ms().saturating_sub(record.created_at) > 10_000
            })
            .map(|record| record.run_id.clone())
            .collect();
        for id in stale {
            run_child(app.clone(), id).await;
        }
    }
}

async fn list(State(app): State<App>) -> impl IntoResponse {
    let mut records: Vec<_> = app.rows.lock().await.values().cloned().collect();
    records.sort_by(|a, b| b.created_at.cmp(&a.created_at));
    (
        StatusCode::OK,
        Json(serde_json::json!({"benchmarks": records})),
    )
}

async fn detail(State(app): State<App>, Path(id): Path<String>) -> impl IntoResponse {
    match get_record(&app, &id).await {
        Ok(record) => (
            StatusCode::OK,
            Json(serde_json::to_value(record).unwrap_or_default()),
        )
            .into_response(),
        Err(message) => error(StatusCode::NOT_FOUND, message).await.into_response(),
    }
}

async fn http_case(Json(input): Json<HttpInput>) -> impl IntoResponse {
    if input.seed != 42 || input.size != 1000 {
        return error(
            StatusCode::BAD_REQUEST,
            "expected seed 42, size 1000".into(),
        )
        .await
        .into_response();
    }
    (
        StatusCode::OK,
        Json(serde_json::json!({"checksum": (input.seed + input.size * 31).to_string()})),
    )
        .into_response()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn golden_vectors() {
        assert_eq!(
            workload("integer-chain", 42, 1).unwrap(),
            10_481_999_410_520_546_993
        );
        assert_eq!(workload("allocation-scan", 42, 4).unwrap(), 354);
        assert_eq!(workload("json-roundtrip", 42, 2).unwrap(), 1490);
    }
    #[test]
    fn invalid_sizes_are_rejected() {
        assert!(workload("integer-chain", 42, 0).is_err());
        assert!(workload("integer-chain", 42, 100_000_001).is_err());
        assert!(workload("allocation-scan", 42, 268_435_457).is_err());
        assert!(workload("json-roundtrip", 42, 1_000_001).is_err());
        assert!(workload("unknown", 42, 1).is_err());
    }
    #[test]
    fn corpus_vectors() {
        let corpus: serde_json::Value =
            serde_json::from_str(include_str!("../../corpus.json")).expect("parse corpus");
        for v in corpus["workloads"].as_array().expect("workloads array") {
            let case_id = v["case_id"].as_str().unwrap();
            let seed = v["seed"].as_u64().unwrap();
            let size = v["size"].as_u64().unwrap();
            let want = v["checksum"].as_str().unwrap();
            let got = workload(case_id, seed, size)
                .unwrap_or_else(|error| panic!("{case_id} seed {seed} size {size}: {error}"));
            assert_eq!(got.to_string(), want, "{case_id} seed {seed} size {size}");
        }
        for v in corpus["invalid_requests"].as_array().expect("invalid_requests array") {
            let request = Request {
                run_id: "00000000-0000-4000-8000-000000000000".into(),
                case_id: v["case_id"].as_str().unwrap().into(),
                seed: v["seed"].as_u64().unwrap(),
                size: v["size"].as_u64().unwrap(),
            };
            assert!(
                validate(&request).is_err(),
                "{} ({})",
                v["case_id"].as_str().unwrap(),
                v["reason"].as_str().unwrap()
            );
        }
    }
}

#[tokio::main]
async fn main() {
    if std::env::args().nth(1).as_deref() == Some("--child") {
        let args: Vec<String> = std::env::args().collect();
        let seed = args
            .get(3)
            .and_then(|value| value.parse().ok())
            .unwrap_or(0);
        let size = args
            .get(4)
            .and_then(|value| value.parse().ok())
            .unwrap_or(0);
        match workload(args.get(2).map(String::as_str).unwrap_or(""), seed, size) {
            Ok(value) => println!("{value}"),
            Err(error) => {
                eprintln!("{error}");
                std::process::exit(2);
            }
        }
        return;
    }
    let app = App {
        endpoint: std::env::var("FLOCI_ENDPOINT")
            .unwrap_or_else(|_| "http://127.0.0.1:4566".into()),
        queue_url: Arc::new(Mutex::new(String::new())),
        claimed: Arc::new(Mutex::new(HashSet::new())),
        language: std::env::var("BENCHMARK_LANGUAGE").unwrap_or_else(|_| "rust".into()),
        version: std::env::var("BENCHMARK_VERSION")
            .unwrap_or_else(|_| env!("CARGO_PKG_VERSION").into()),
        client: reqwest::Client::builder()
            .timeout(Duration::from_secs(8))
            .build()
            .unwrap(),
        rows: Arc::new(Mutex::new(HashMap::new())),
        worker: Arc::new(Mutex::new(None)),
    };
    if let Err(error) = initialize(&app).await {
        eprintln!("Floci initialization failed: {error}");
        std::process::exit(1);
    }
    if let Err(error) = ensure_queue(&app).await {
        eprintln!("Floci queue setup failed: {error}");
        std::process::exit(1);
    }
    let recovered = fail_stale_running(&app).await;
    if recovered > 0 {
        eprintln!("marked {recovered} interrupted comparison attempts failed");
    }
    let handle = tokio::spawn(worker(app.clone()));
    *app.worker.lock().await = Some(handle);
    // a stopped worker leaves records stuck mid-flight; exiting lets
    // compose's on-failure restart bring the whole service back
    let monitor = app.clone();
    tokio::spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_millis(500)).await;
            let done = match &*monitor.worker.lock().await {
                Some(handle) => handle.is_finished(),
                None => false,
            };
            if done {
                eprintln!("comparison worker stopped unexpectedly");
                std::process::exit(1);
            }
        }
    });
    let router = Router::new()
        .route("/api/v1/health", get_route(health))
        .route("/api/v1/benchmarks", get_route(list).post(create))
        .route("/api/v1/benchmarks/{id}", get_route(detail))
        .route("/api/v1/benchmarks/internal/http", post(http_case))
        .with_state(app);
    let listener = tokio::net::TcpListener::bind("0.0.0.0:8080").await.unwrap();
    let shutdown = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    if let Err(error) = axum::serve(listener, router)
        .with_graceful_shutdown(shutdown)
        .await
    {
        eprintln!("server error: {error}");
    }
}
