#!/bin/sh
# Idempotently ensure the Floci SNS topic, SQS queue and raw-delivery
# subscription the benchmark pipeline relies on. Safe to rerun.
set -eu

ENDPOINT=${FLOCI_ENDPOINT:-http://127.0.0.1:4566}
QUEUE=oxl-benchmark-runs
TOPIC=oxl-benchmark-runs
QUEUE_ARN="arn:aws:sqs:us-east-1:000000000000:$QUEUE"
TOPIC_ARN="arn:aws:sns:us-east-1:000000000000:$TOPIC"
QUEUE_VISIBILITY=900
QUEUE_WAIT=20
post() {
  curl -fsS -X POST "$ENDPOINT" -H 'Content-Type: application/x-www-form-urlencoded' -d "$1"
}

if ! post "Action=GetQueueUrl&QueueName=$QUEUE&Version=2012-11-05" | grep -q QueueUrl; then
  post "Action=CreateQueue&QueueName=$QUEUE&Attribute.1.Name=VisibilityTimeout&Attribute.1.Value=$QUEUE_VISIBILITY&Attribute.2.Name=ReceiveMessageWaitTimeSeconds&Attribute.2.Value=$QUEUE_WAIT&Version=2012-11-05" >/dev/null
  echo "created queue $QUEUE"
fi
if ! post "Action=GetTopicAttributes&TopicArn=$TOPIC_ARN&Version=2010-03-31" | grep -q TopicArn; then
  post "Action=CreateTopic&Name=$TOPIC&Version=2010-03-31" >/dev/null
  echo "created topic $TOPIC"
fi

# one raw-delivery subscription; ListSubscriptionsByTopic is the truth
EXISTING=$(post "Action=ListSubscriptionsByTopic&TopicArn=$TOPIC_ARN&Version=2010-03-31")
if ! echo "$EXISTING" | grep -q "$QUEUE_ARN"; then
  post "Action=Subscribe&TopicArn=$TOPIC_ARN&Protocol=sqs&Endpoint=$(printf %s "$QUEUE_ARN" | sed 's/:/%3A/g')&Attributes.entry.1.key=RawMessageDelivery&Attributes.entry.1.value=true&Version=2010-03-31" >/dev/null
  echo "subscribed $QUEUE to $TOPIC (RawMessageDelivery=true)"
fi
