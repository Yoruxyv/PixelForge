// Read PixelForge's web manifest through the kind mapping or inside the Minikube namespace.
// Limit connections, wall time, bytes per response and total request rate.
package main

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"os"
	"sync"
	"sync/atomic"
	"time"
)

func main() {
	url := "http://127.0.0.1:18081/site.webmanifest"
	if os.Getenv("PF_IN_CLUSTER") == "true" {
		url = "http://frontend:8080/site.webmanifest"
	}
	start := time.Now()
	var totalMicros atomic.Int64
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	var ok, failed atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < 24; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			client := http.Client{Timeout: 3 * time.Second, Transport: &http.Transport{MaxIdleConnsPerHost: 1, IdleConnTimeout: 10 * time.Second}}
			ticker := time.NewTicker(4 * time.Millisecond)
			defer ticker.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
				}
				sent := time.Now()
				req, _ := http.NewRequestWithContext(ctx, "GET", url, nil)
				resp, err := client.Do(req)
				if err == nil {
					n, readErr := io.Copy(io.Discard, io.LimitReader(resp.Body, 16384))
					resp.Body.Close()
					if resp.StatusCode == 200 && n > 0 && n < 16384 && readErr == nil {
						totalMicros.Add(time.Since(sent).Microseconds())
						ok.Add(1)
						continue
					}
				}
				if ctx.Err() == nil {
					failed.Add(1)
				}
			}
		}()
	}
	wg.Wait()
	fmt.Printf("success=%d failures=%d\n", ok.Load(), failed.Load())
	if n := ok.Load(); n > 0 {
		fmt.Printf("successful_rps=%.1f mean_ms=%.3f\n", float64(n)/time.Since(start).Seconds(), float64(totalMicros.Load())/float64(n)/1000)
	}
	if ok.Load() == 0 || failed.Load() != 0 {
		os.Exit(1)
	}
}
