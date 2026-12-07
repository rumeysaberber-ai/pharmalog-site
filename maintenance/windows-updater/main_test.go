package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"testing"
	"unicode/utf8"
)

func TestEmbeddedPayloadVersionAndIntegrity(t *testing.T) {
	script, payload, err := extractBundle(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(payload)
	if err != nil {
		t.Fatal(err)
	}
	if fmt.Sprintf("%x", sha256.Sum256(data)) != payloadSHA256 {
		t.Fatal("wrong payload digest")
	}
	archive, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, file := range archive.File {
		if file.Name == "pharmalog_version.json" {
			input, err := file.Open()
			if err != nil {
				t.Fatal(err)
			}
			body, err := io.ReadAll(input)
			input.Close()
			if err != nil {
				t.Fatal(err)
			}
			var version struct {
				Version string `json:"version"`
			}
			if err := json.Unmarshal(body, &version); err != nil {
				t.Fatal(err)
			}
			if version.Version != "1.0.28" {
				t.Fatal("unexpected application version")
			}
			found = true
		}
	}
	if !found {
		t.Fatal("version not embedded")
	}
	content, err := os.ReadFile(script)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.HasPrefix(content, []byte{0xef, 0xbb, 0xbf}) {
		t.Fatal("UTF-8 BOM missing for PowerShell 5.1")
	}
	if !utf8.Valid(content) {
		t.Fatal("invalid UTF-8")
	}
	if !bytes.Contains(content, []byte("Güncellemeyi Kur")) {
		t.Fatal("Turkish text damaged")
	}
	if !bytes.Contains(content, []byte("FolderBrowserDialog")) {
		t.Fatal("folder selection missing")
	}
}

func TestExtractionFailureDoesNotReturnPartialBundle(t *testing.T) {
	missing := filepath.Join(t.TempDir(), "missing", "folder")
	script, payload, err := extractBundle(missing)
	if err == nil || script != "" || payload != "" {
		t.Fatal("expected safe extraction error")
	}
}
