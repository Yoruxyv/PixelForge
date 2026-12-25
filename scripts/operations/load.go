// Read PixelForge's web manifest over the loopback kind Service mapping.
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
				req, _ := http.NewRequestWithContext(ctx, "GET", "http://127.0.0.1:18081/site.webmanifest", nil)
				resp, err := client.Do(req)
				if err == nil {
					n, readErr := io.Copy(io.Discard, io.LimitReader(resp.Body, 16384))
					resp.Body.Close()
					if resp.StatusCode == 200 && n > 0 && n < 16384 && readErr == nil {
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
	if ok.Load() == 0 || failed.Load() != 0 {
		os.Exit(1)
	}
}
