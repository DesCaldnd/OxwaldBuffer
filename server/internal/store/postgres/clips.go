package postgres

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
)

func (s *Store) PutClip(clip store.Clip, historySize int) (evicted []string, err error) {
	clip.ChunkCount = uint32(len(clip.Chunks))
	if clip.Chunks == nil {
		clip.Chunks = [][]byte{}
	}
	var expiration *int64
	if expires := clip.SensitiveExpiry(); !expires.IsZero() {
		v := expires.UnixNano()
		expiration = &v
	}
	err = s.namespaceWrite(clip.Namespace, func(ctx context.Context, tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO buffer_clips (namespace, id, received_ns, pinned, sensitive_expiry_ns, record, chunks)
			VALUES ($1, $2, $3, $4, $5, $6, $7)`, clip.Namespace, clip.ID, clip.ReceivedAt.UnixNano(), clip.Pinned, expiration, clip.ClipMeta, clip.Chunks); err != nil {
			return storeError(err)
		}
		evicted, err = evictClips(ctx, tx, clip.Namespace, historySize)
		if err != nil || clip.SensitiveTTLSeconds > 0 {
			return err
		}
		return queueReceipt(ctx, tx, clip.Namespace, clip.ID, "clip", clip.SenderID)
	})
	return evicted, err
}

func evictClips(ctx context.Context, tx pgx.Tx, ns string, historySize int) ([]string, error) {
	if historySize <= 0 {
		return nil, nil
	}
	return collect[string](tx.Query(ctx, `WITH expired AS (
		DELETE FROM buffer_clips WHERE namespace = $1 AND NOT pinned AND id IN (
			SELECT id FROM buffer_clips WHERE namespace = $1 AND NOT pinned ORDER BY received_ns DESC, seq DESC OFFSET $2
		) RETURNING id, received_ns, seq
	) SELECT id FROM expired ORDER BY received_ns, seq`, ns, historySize))
}

func (s *Store) EvictClips(ns string, historySize int) (evicted []string, err error) {
	if historySize <= 0 {
		return nil, nil
	}
	err = s.namespaceWrite(ns, func(ctx context.Context, tx pgx.Tx) error {
		evicted, err = evictClips(ctx, tx, ns, historySize)
		return err
	})
	return evicted, err
}

func (s *Store) SetClipPinned(ns, id string, pinned bool, at time.Time, by string) (store.ClipMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var meta store.ClipMeta
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, `SELECT record FROM buffer_clips WHERE namespace = $1 AND id = $2 FOR UPDATE`, ns, id).Scan(&meta); err != nil {
			return storeError(err)
		}
		meta = store.WithPin(meta, pinned, at, by)
		_, err := tx.Exec(ctx, `UPDATE buffer_clips SET pinned = $3, record = $4 WHERE namespace = $1 AND id = $2`, ns, id, pinned, meta)
		return err
	})
	return meta, err
}

func (s *Store) GetClip(ns, id string) (store.Clip, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var clip store.Clip
	err := s.pool.QueryRow(ctx, `SELECT record, chunks FROM buffer_clips WHERE namespace = $1 AND id = $2`, ns, id).Scan(&clip.ClipMeta, &clip.Chunks)
	return clip, storeError(err)
}

func (s *Store) GetClipMeta(ns, id string) (store.ClipMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var meta store.ClipMeta
	err := s.pool.QueryRow(ctx, `SELECT record FROM buffer_clips WHERE namespace = $1 AND id = $2`, ns, id).Scan(&meta)
	return meta, storeError(err)
}

func (s *Store) HasClip(ns, id string) (bool, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var found bool
	err := s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM buffer_clips WHERE namespace = $1 AND id = $2)`, ns, id).Scan(&found)
	return found, err
}

func (s *Store) LatestClip(ns string) (store.Clip, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var clip store.Clip
	err := s.pool.QueryRow(ctx, `SELECT record, chunks FROM buffer_clips WHERE namespace = $1 ORDER BY received_ns DESC, seq DESC LIMIT 1`, ns).Scan(&clip.ClipMeta, &clip.Chunks)
	return clip, storeError(err)
}

func (s *Store) ListClips(ns string, limit int) ([]store.ClipMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[store.ClipMeta](s.pool.Query(ctx, `SELECT record FROM buffer_clips WHERE namespace = $1
		ORDER BY received_ns DESC, seq DESC LIMIT NULLIF(GREATEST($2::bigint, 0), 0)`, ns, limit))
}

func (s *Store) DeleteClip(ns, id string) error {
	ctx, cancel := queryContext()
	defer cancel()
	var removed string
	return storeError(s.pool.QueryRow(ctx, `DELETE FROM buffer_clips WHERE namespace = $1 AND id = $2 RETURNING id`, ns, id).Scan(&removed))
}

func (s *Store) ExpireClips(ns string, before time.Time) ([]string, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[string](s.pool.Query(ctx, `WITH expired AS (
		DELETE FROM buffer_clips WHERE namespace = $1 AND NOT pinned AND received_ns < $2 RETURNING id, received_ns, seq
	) SELECT id FROM expired ORDER BY received_ns, seq`, ns, cutoffNS(before)))
}

func (s *Store) ExpireSensitiveClips(ns string, now time.Time) ([]string, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[string](s.pool.Query(ctx, `DELETE FROM buffer_clips WHERE namespace = $1 AND sensitive_expiry_ns <= $2 RETURNING id`, ns, cutoffNS(now)))
}
