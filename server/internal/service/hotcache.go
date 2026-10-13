package service

import (
	"context"
	"io"
	"time"

	"buffer/server/internal/cache"
	"buffer/server/internal/store"
)

// The optional hot cache (Options.Cache, config cache.redis, README §6.6)
// holds the ciphertext chunks of recent clips and small files. Metadata is
// always read from the store first, so visibility, expiry and deletion are
// decided by the store alone; the cache only replaces the chunk read.

func (s *Server) cacheOn() bool { return s.opts.Cache != nil }

// cacheableClip: the cache is on and the clip is small enough.
func (s *Server) cacheableClip(m store.ClipMeta) bool {
	limit := s.cacheCfg.MaxClipBytes
	return s.cacheOn() && limit > 0 && m.CiphertextSize <= uint64(limit)
}

func (s *Server) cacheableFile(ciphertext uint64) bool {
	limit := s.cacheCfg.MaxFileBytes
	return s.cacheOn() && limit > 0 && ciphertext <= uint64(limit)
}

// clipCacheTTL is how long a clip may stay cached: cache.redis.clip_ttl, but
// never past the clip's own expiry (clip TTL unless pinned, and always the
// sensitive expiry, contract v1.2 §13.2).
func (s *Server) clipCacheTTL(m store.ClipMeta) time.Duration {
	ttl := s.cacheCfg.ClipTTL
	if exp := clipExpiresAt(m, s.Config().EffectiveLimits(m.Namespace).ClipTTL()); !exp.IsZero() {
		ttl = min(ttl, exp.Sub(s.now()))
	}
	return ttl
}

// fileCacheTTL: cache.redis.file_ttl, never past the file's expiry.
func (s *Server) fileCacheTTL(m store.FileMeta) time.Duration {
	exp := m.ReceivedAt.Add(fileTTL(s.Config(), m.Namespace))
	return min(s.cacheCfg.FileTTL, exp.Sub(s.now()))
}

// cachePutClip fills the cache after a store read. A delete may have
// committed (and queued its invalidation) between that read and this Put:
// the item is looked up again after the Put is queued and, if it is gone
// or replaced, invalidated once more. Cache operations run in submission
// order, so either that second invalidation or the deleter's own one comes
// after the Put — deleted ciphertext is not left in Redis until its TTL.
func (s *Server) cachePutClip(m store.ClipMeta, chunks [][]byte) {
	if !s.cacheableClip(m) || uint32(len(chunks)) != m.ChunkCount {
		return
	}
	s.opts.Cache.Put(cache.KindClip, m.Namespace, m.ID, cache.Entry{ReceivedAt: m.ReceivedAt, Chunks: chunks}, s.clipCacheTTL(m))
	if cur, err := s.opts.Store.GetClipMeta(m.Namespace, m.ID); err != nil || !cur.ReceivedAt.Equal(m.ReceivedAt) || !clipVisible(cur, s.now()) {
		s.opts.Cache.Delete(cache.KindClip, m.Namespace, m.ID)
	}
}

// cachePutFile: as cachePutClip.
func (s *Server) cachePutFile(m store.FileMeta, chunks [][]byte) {
	if !s.cacheableFile(m.CiphertextSize) || !validFileChunks(m, chunks) {
		return
	}
	s.opts.Cache.Put(cache.KindFile, m.Namespace, m.ID, cache.Entry{ReceivedAt: m.ReceivedAt, Chunks: chunks}, s.fileCacheTTL(m))
	if cur, err := s.opts.Store.GetFile(m.Namespace, m.ID); err != nil || !cur.ReceivedAt.Equal(m.ReceivedAt) {
		s.opts.Cache.Delete(cache.KindFile, m.Namespace, m.ID)
	}
}

func (s *Server) cacheDropClips(ns string, ids ...string) {
	if s.cacheOn() {
		s.opts.Cache.Delete(cache.KindClip, ns, ids...)
	}
}

func (s *Server) cacheDropFiles(ns string, ids ...string) {
	if s.cacheOn() {
		s.opts.Cache.Delete(cache.KindFile, ns, ids...)
	}
}

func (s *Server) cacheDropNamespace(ns string) {
	if s.cacheOn() {
		s.opts.Cache.DeleteNamespace(ns)
	}
}

// cachedClipChunks returns the cached chunks of clip m (checked against m).
func (s *Server) cachedClipChunks(ctx context.Context, m store.ClipMeta) ([][]byte, bool) {
	if !s.cacheableClip(m) {
		return nil, false
	}
	chunks, ok := s.opts.Cache.Get(ctx, cache.KindClip, m.Namespace, m.ID, m.ReceivedAt)
	if !ok || uint32(len(chunks)) != m.ChunkCount {
		return nil, false
	}
	var total uint64
	for _, c := range chunks {
		total += uint64(len(c))
	}
	return chunks, total == m.CiphertextSize
}

func validFileChunks(m store.FileMeta, chunks [][]byte) bool {
	if uint32(len(chunks)) != m.ChunkCount {
		return false
	}
	for i, c := range chunks {
		if len(c) != fileChunkLen(m.PlaintextSize, m.ChunkSize, m.ChunkCount, uint32(i)) {
			return false
		}
	}
	return true
}

// loadClip returns a visible clip of ns (the newest visible one for id ""),
// its chunks from the hot cache when possible.
func (s *Server) loadClip(ctx context.Context, ns, id string) (store.Clip, error) {
	if !s.cacheOn() {
		if id == "" {
			return s.latestVisibleClip(ns)
		}
		clip, err := s.opts.Store.GetClip(ns, id)
		if err == nil && !clipVisible(clip.ClipMeta, s.now()) {
			err = store.ErrNotFound
		}
		return clip, err
	}
	var m store.ClipMeta
	var err error
	if id == "" {
		m, err = s.latestVisibleMeta(ns)
	} else if m, err = s.opts.Store.GetClipMeta(ns, id); err == nil && !clipVisible(m, s.now()) {
		err = store.ErrNotFound
	}
	if err != nil {
		return store.Clip{}, err
	}
	if chunks, ok := s.cachedClipChunks(ctx, m); ok {
		return store.Clip{ClipMeta: m, Chunks: chunks}, nil
	}
	clip, err := s.opts.Store.GetClip(ns, m.ID)
	if err != nil {
		return store.Clip{}, err
	}
	// Deleted (and maybe re-created) in between: decide on the fresh copy.
	if !clipVisible(clip.ClipMeta, s.now()) {
		return store.Clip{}, store.ErrNotFound
	}
	s.cachePutClip(clip.ClipMeta, clip.Chunks)
	return clip, nil
}

// fileChunks returns all chunks of a small file: from the hot cache, else
// read from the blob store (and cached). ok is false when the file is not
// cacheable; the caller then streams it from the blob store.
func (s *Server) fileChunks(ctx context.Context, m store.FileMeta) (chunks [][]byte, ok bool, err error) {
	if !s.cacheableFile(m.CiphertextSize) {
		return nil, false, nil
	}
	if c, hit := s.opts.Cache.Get(ctx, cache.KindFile, m.Namespace, m.ID, m.ReceivedAt); hit && validFileChunks(m, c) {
		return c, true, nil
	}
	rd, err := s.opts.Blobs.Open(m.Namespace, m.ID, 0)
	if err != nil {
		return nil, true, err
	}
	defer func() { _ = rd.Close() }()
	buf := make([]byte, m.CiphertextSize)
	if _, err := io.ReadFull(rd, buf); err != nil {
		return nil, true, err
	}
	chunks = make([][]byte, m.ChunkCount)
	for i := range chunks {
		n := fileChunkLen(m.PlaintextSize, m.ChunkSize, m.ChunkCount, uint32(i))
		chunks[i], buf = buf[:n:n], buf[n:]
	}
	s.cachePutFile(m, chunks)
	return chunks, true, nil
}
