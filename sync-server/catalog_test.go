package main

import (
	"net/url"
	"strings"
	"testing"
)

func TestCatalogParsesAndFilters(t *testing.T) {
	ratings, err := parseRatings(strings.NewReader("tconst\taverageRating\tnumVotes\n" +
		"tt0111161\t9.3\t3000000\ntt0000001\t5.7\t2100\ntt0068646\t9.2\t2000000\ntt0903747\t9.5\t2300000\n" +
		"tt9999999\t9.8\t1200\ntt0000002\t6.0\t50\n"))
	if err != nil || len(ratings) != 6 {
		t.Fatalf("ratings %d, %v", len(ratings), err)
	}
	if r, v, ok := lookupRating(ratings, 111161); !ok || r != 93 || v != 3000000 {
		t.Fatalf("lookup %v %v %v", r, v, ok)
	}
	if _, _, ok := lookupRating(ratings, 42); ok {
		t.Fatal("found a title that isn't there")
	}
	basics := "tconst\ttitleType\tprimaryTitle\toriginalTitle\tisAdult\tstartYear\tendYear\truntimeMinutes\tgenres\n" +
		"tt0111161\tmovie\tThe Shawshank Redemption\tThe Shawshank Redemption\t0\t1994\t\\N\t142\tDrama\n" +
		"tt0068646\tmovie\tThe Godfather\tThe Godfather\t0\t1972\t\\N\t175\tCrime,Drama\n" +
		"tt0903747\ttvSeries\tBreaking Bad\tBreaking Bad\t0\t2008\t2013\t49\tCrime,Drama,Thriller\n" +
		"tt0000001\tshort\tCarmencita\tCarmencita\t0\t1894\t\\N\t1\tDocumentary,Short\n" +
		"tt9999999\tmovie\tObscure\tObscure\t0\t2020\t\\N\t90\tDrama\n" +
		"tt0000002\tmovie\tFew votes\tFew votes\t0\t2001\t\\N\t90\tDrama\n"
	titles, err := parseBasics(strings.NewReader(basics), ratings, 1000)
	if err != nil || len(titles) != 4 {
		t.Fatalf("titles %+v, %v", titles, err)
	}
	q := func(s string) discoverQuery { v, _ := url.ParseQuery(s); return parseDiscover(v) }
	names := func(ts []catTitle) (out []string) {
		for _, t := range ts {
			out = append(out, t.Name)
		}
		return
	}
	if got := names(match(titles, q("sort=rating"))); strings.Join(got, "|") != "The Shawshank Redemption|The Godfather" {
		t.Errorf("top rated films: %v", got) // Obscure has too few votes for the rating sort
	}
	if got := names(match(titles, q("sort=rating&votes=1000"))); got[0] != "Obscure" {
		t.Errorf("with any votes: %v", got)
	}
	if got := names(match(titles, q("sort=oldest&genre=crime"))); strings.Join(got, "|") != "The Godfather" {
		t.Errorf("crime: %v", got)
	}
	if got := names(match(titles, q("from=1990&to=1999"))); strings.Join(got, "|") != "The Shawshank Redemption" {
		t.Errorf("1990s: %v", got)
	}
	if got := names(match(titles, q("type=tv&min=9"))); strings.Join(got, "|") != "Breaking Bad" {
		t.Errorf("series: %v", got)
	}
	if bb := match(titles, q("type=tv"))[0]; bb.EndYear != 2013 || bb.Runtime != 49 || len(genreNames(bb.Genres)) != 3 {
		t.Errorf("Breaking Bad %+v", bb)
	}
}
