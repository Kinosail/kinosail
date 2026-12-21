package servertest

import (
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/MikeO7/kinosail/packages/playback"
)

func realHLSLifecycle(t *testing.T, cache string) context.Context {
	t.Helper()
	lifecycle, cancel := context.WithCancel(context.WithoutCancel(t.Context()))
	t.Cleanup(func() {
		defer cancel()
		ctx, stop := context.WithTimeout(lifecycle, 45*time.Second)
		defer stop()
		if !playback.WaitHLSChange(ctx, nil, nil, func() error { return finalizedRealHLSCache(cache) }) {
			t.Error("real HLS encoder did not finalize its cached variants before cleanup")
		}
	})
	return lifecycle
}

func finalizedRealHLSCache(cache string) error {
	return filepath.WalkDir(cache, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.IsDir() || entry.Name() != "index.m3u8" || !playback.QualityDirectory(filepath.Base(filepath.Dir(path))) {
			return nil
		}
		if _, ok := completeRealHLSVariant(path); !ok {
			return errors.Join(os.ErrNotExist, errors.New("variant is still encoding"))
		}
		return nil
	})
}

func completeRealHLSVariant(index string) ([]byte, bool) {
	directory := filepath.Dir(index)
	if playback.FinalizedVariant(directory) {
		playlist, err := playback.ReadHLSPlaylist(index)
		return playlist, err == nil
	}
	projection := filepath.Join(filepath.Dir(directory), ".projection-"+filepath.Base(directory)+".m3u8")
	playlist, err := playback.ReadHLSPlaylist(projection)
	return playlist, err == nil && playback.PlaylistHas(playlist, "#EXT-X-PLAYLIST-TYPE:VOD") &&
		playback.PlaylistHas(playlist, "#EXT-X-ENDLIST") && playback.FinalizedVariantFiles(directory, playlist)
}
