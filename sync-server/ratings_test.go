package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestTitleScores(t *testing.T) {
	body := `{"ratings":[{"source":"imdb","value":8.7},{"source":"tomatoes","value":0},{"source":"popcorn","value":90}]}`
	scores, err := titleScores(strings.NewReader(body))
	if err != nil || len(scores) != 2 || scores["critics"] != 0 || scores["imdb"] != 8.7 {
		t.Fatalf("Unexpected ratings %v, %v", scores, err)
	}
	body = `{"ratings":[{"source":"tomatoes","value":null},{"source":"imdb","value":99}]}`
	if scores, err := titleScores(strings.NewReader(body)); err != nil || len(scores) != 0 {
		t.Fatalf("Expected no scores, got %v, %v", scores, err)
	}
}

func TestRatingsWithoutKey(t *testing.T) {
	s, _ := newTestServer(t)
	for query, want := range map[string]int{
		"type=movie&id=8": 200, "type=show&id=8": 200, "type=tv&id=8": 400, "type=show&id=0": 400, "type=movie&id=1/2": 400,
	} {
		w := httptest.NewRecorder()
		s.handleRatings(w, httptest.NewRequest("GET", "/api/ratings?"+query, nil))
		if w.Code != want || (want == 200 && strings.TrimSpace(w.Body.String()) != "{}") {
			t.Errorf("%s returned %d %s", query, w.Code, w.Body.String())
		}
	}
}
