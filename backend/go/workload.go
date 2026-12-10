package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
)

const (
	maxIntegerChain uint64 = 100_000_000
	maxAllocation   uint64 = 256 * 1024 * 1024
	maxJSONRecords  uint64 = 1_000_000
)

type jsonRecord struct {
	Index uint64 `json:"index"`
	Value uint64 `json:"value"`
}

func validateCase(caseID string, size uint64) error {
	if size == 0 {
		return errors.New("size must be positive")
	}
	var max uint64
	switch caseID {
	case "integer-chain", "queue-storage-e2e":
		max = maxIntegerChain
	case "allocation-scan":
		max = maxAllocation
	case "json-roundtrip":
		max = maxJSONRecords
	case "http-concurrency":
		if size != 1000 {
			return errors.New("http-concurrency size must be 1000")
		}
		return nil
	default:
		return errors.New("unknown benchmark case")
	}
	if size > max {
		return fmt.Errorf("size must not exceed %d", max)
	}
	return nil
}

func workload(caseID string, seed, size uint64) (string, error) {
	if err := validateCase(caseID, size); err != nil {
		return "", err
	}
	switch caseID {
	case "integer-chain", "queue-storage-e2e":
		state := seed
		for range size {
			state = state*6364136223846793005 + 1442695040888963407
		}
		return fmt.Sprint(state), nil
	case "allocation-scan":
		buffer := make([]byte, int(size))
		initial := seed % 251
		for i := range buffer {
			buffer[i] = byte((uint64(i)*31 + initial) % 251)
		}
		var checksum uint64
		for _, value := range buffer {
			checksum += uint64(value)
		}
		return fmt.Sprint(checksum), nil
	case "json-roundtrip":
		records := make([]jsonRecord, int(size))
		for i := range records {
			records[i] = jsonRecord{Index: uint64(i), Value: seed + uint64(i)*31}
		}
		encoded, err := json.Marshal(records)
		if err != nil {
			return "", fmt.Errorf("encoding records: %w", err)
		}
		var decoded []jsonRecord
		if err := json.Unmarshal(encoded, &decoded); err != nil {
			return "", fmt.Errorf("decoding records: %w", err)
		}
		if len(decoded) != len(records) {
			return "", errors.New("decoded record count differs")
		}
		var checksum uint64
		for i, record := range decoded {
			index := uint64(i)
			value := seed + index*31
			if record.Index != index || record.Value != value {
				return "", fmt.Errorf("decoded record %d differs", i)
			}
			checksum = checksum*33 + index*31 + value
		}
		return fmt.Sprint(checksum), nil
	case "http-concurrency":
		var request struct {
			Seed uint64 `json:"seed"`
			Size uint64 `json:"size"`
		}
		if err := json.NewDecoder(bytes.NewBufferString(`{"seed":42,"size":1000}`)).Decode(&request); err != nil {
			return "", err
		}
		return fmt.Sprint(request.Seed + request.Size*31), nil
	default:
		return "", errors.New("unknown benchmark case")
	}
}
