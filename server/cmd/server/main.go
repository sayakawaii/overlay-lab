package main

import (
	"flag"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/sayakawaii/overlay-lab/server/api"
	"github.com/sayakawaii/overlay-lab/server/capture"
	"github.com/sayakawaii/overlay-lab/server/ovs"
)

func main() {
	addr := flag.String("addr", ":8080", "listen address")
	static := flag.String("static", "", "optional directory for static UI")
	root := flag.String("root", "", "overlay-lab repo root")
	flag.Parse()

	repoRoot := *root
	if repoRoot == "" {
		if env := os.Getenv("OVERLAY_LAB_ROOT"); env != "" {
			repoRoot = env
		} else {
			cwd, _ := os.Getwd()
			if filepath.Base(cwd) == "server" {
				repoRoot = filepath.Dir(cwd)
			} else {
				repoRoot = cwd
			}
		}
	}

	apiServer := api.New(repoRoot, ovs.New(repoRoot), capture.NewSniffer())
	apiHandler := apiServer.Handler()

	mux := http.NewServeMux()
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		apiHandler.ServeHTTP(w, r)
	})
	mux.HandleFunc("/api", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "/api/health", http.StatusTemporaryRedirect)
	})

	if *static != "" {
		if st, err := os.Stat(*static); err != nil || !st.IsDir() {
			log.Fatalf("static dir: %v", err)
		}
		fileServer := http.FileServer(http.Dir(*static))
		mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
			if strings.HasPrefix(r.URL.Path, "/api") {
				apiHandler.ServeHTTP(w, r)
				return
			}
			fileServer.ServeHTTP(w, r)
		})
	}

	log.Printf("overlay-lab-server root=%s listening on %s", repoRoot, *addr)
	log.Fatal(http.ListenAndServe(*addr, mux))
}
