package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

var ratingsHTTP = &http.Client{
	Timeout:       7 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// Only return the public scores. The provider key and raw error responses must stay here.
func titleScores(body io.Reader) (map[string]float64, error) {
	var data struct {
		Ratings []struct {
			Source string
			Value  *float64
		}
	}
	if err := json.NewDecoder(io.LimitReader(body, 1<<20)).Decode(&data); err != nil {
		return nil, err
	}
	out := map[string]float64{}
	for _, rating := range data.Ratings {
		if rating.Value == nil {
			continue
		}
		v := *rating.Value
		switch {
		case rating.Source == "tomatoes" && v >= 0 && v <= 100:
			out["critics"] = v
		case rating.Source == "imdb" && v > 0 && v <= 10:
			out["imdb"] = v
		}
	}
	return out, nil
}

func (s *server) handleRatings(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	kind := q.Get("type")
	id, err := strconv.ParseUint(q.Get("id"), 10, 32)
	if err != nil || id == 0 || (kind != "movie" && kind != "show") {
		apiError(w, http.StatusBadRequest, "Invalid title")
		return
	}
	key := s.setting("mdbListAPIKey")
	if key == "" {
		writeJSON(w, http.StatusOK, struct{}{})
		return
	}
	endpoint := "https://api.mdblist.com/tmdb/" + kind + "/" + strconv.FormatUint(id, 10) + "?apikey=" + url.QueryEscape(key)
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, endpoint, nil)
	if err != nil {
		apiError(w, http.StatusInternalServerError, "Ratings unavailable")
		return
	}
	res, err := ratingsHTTP.Do(req)
	if err != nil {
		apiError(w, http.StatusBadGateway, "Ratings unavailable")
		return
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		apiError(w, http.StatusBadGateway, "Ratings unavailable")
		return
	}
	scores, err := titleScores(res.Body)
	if err != nil {
		apiError(w, http.StatusBadGateway, "Ratings unavailable")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "private, max-age=3600")
	json.NewEncoder(w).Encode(scores)
}
