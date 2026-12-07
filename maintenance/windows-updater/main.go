package main

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

//go:embed assets/installer.ps1 assets/payload.zip
var bundle embed.FS

const payloadSHA256 = "4052b18fcd2921a95a154d83ff5f6e5de8c0abe01eab189d0cea1b711a1fc33c"

func extractBundle(directory string) (string, string, error) {
	payload, err := bundle.ReadFile("assets/payload.zip")
	if err != nil {
		return "", "", err
	}
	if fmt.Sprintf("%x", sha256.Sum256(payload)) != payloadSHA256 {
		return "", "", fmt.Errorf("Güncelleme paketinin bütünlüğü doğrulanamadı")
	}
	script, err := bundle.ReadFile("assets/installer.ps1")
	if err != nil {
		return "", "", err
	}
	// Windows PowerShell 5.1 requires a BOM to read Turkish UTF-8 correctly.
	if !bytes.HasPrefix(script, []byte{0xef, 0xbb, 0xbf}) {
		script = append([]byte{0xef, 0xbb, 0xbf}, script...)
	}
	scriptPath := filepath.Join(directory, "installer.ps1")
	payloadPath := filepath.Join(directory, "payload.zip")
	if err = os.WriteFile(scriptPath, script, 0600); err != nil {
		return "", "", err
	}
	if err = os.WriteFile(payloadPath, payload, 0600); err != nil {
		return "", "", err
	}
	return scriptPath, payloadPath, nil
}

func runInstaller() error {
	directory, err := os.MkdirTemp("", "PharmaLog-Update-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(directory)
	script, payload, err := extractBundle(directory)
	if err != nil {
		return err
	}
	executable, err := os.Executable()
	if err != nil {
		return err
	}
	powershell := filepath.Join(os.Getenv("WINDIR"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	command := exec.Command(powershell, "-NoLogo", "-NoProfile", "-NonInteractive", "-STA", "-ExecutionPolicy", "Bypass", "-File", script,
		"-PayloadPath", payload, "-ExpectedSha256", payloadSHA256, "-SuggestedDirectory", filepath.Dir(executable))
	configureProcess(command)
	log, err := os.Create(filepath.Join(directory, "installer.log"))
	if err != nil {
		return err
	}
	command.Stdout = log
	command.Stderr = log
	err = command.Run()
	log.Close()
	if err != nil {
		detail, _ := os.ReadFile(filepath.Join(directory, "installer.log"))
		destination := filepath.Join(os.TempDir(), "PharmaLog-Guncelleme-Hata.log")
		_ = os.WriteFile(destination, detail, 0600)
		return fmt.Errorf("Kurucu başlatılamadı. Hata kaydı: %s\n%v", destination, err)
	}
	return nil
}

func main() {
	if err := runInstaller(); err != nil {
		showError(err.Error())
		os.Exit(1)
	}
}
