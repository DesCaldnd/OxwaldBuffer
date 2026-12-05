package postgres

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
)

func (s *Store) PutFile(file store.FileMeta) error {
	return s.namespaceWrite(file.Namespace, func(ctx context.Context, tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO buffer_files (namespace, id, received_ns, quota_cost, record) VALUES ($1, $2, $3, $4, $5)`,
			file.Namespace, file.ID, file.ReceivedAt.UnixNano(), store.FileCost(file.PlaintextSize, file.ChunkCount), file)
		if err != nil {
			return storeError(err)
		}
		return queueReceipt(ctx, tx, file.Namespace, file.ID, "file", file.SenderID)
	})
}

func (s *Store) GetFile(ns, id string) (store.FileMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var file store.FileMeta
	err := s.pool.QueryRow(ctx, `SELECT record FROM buffer_files WHERE namespace = $1 AND id = $2`, ns, id).Scan(&file)
	return file, storeError(err)
}

func (s *Store) ListFiles(ns string, after store.FilePos, cutoff time.Time, limit int) ([]store.FileMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[store.FileMeta](s.pool.Query(ctx, `SELECT record FROM buffer_files
		WHERE namespace = $1 AND received_ns > $2 AND ($3::boolean OR (received_ns, id) < ($4::bigint, $5::text))
		ORDER BY received_ns DESC, id DESC LIMIT NULLIF(GREATEST($6::bigint, 0), 0)`,
		ns, cutoffNS(cutoff), after.IsZero(), cutoffNS(after.ReceivedAt), after.ID, limit))
}

func (s *Store) DeleteFile(ns, id string) (store.FileMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var file store.FileMeta
	err := s.pool.QueryRow(ctx, `DELETE FROM buffer_files WHERE namespace = $1 AND id = $2 RETURNING record`, ns, id).Scan(&file)
	return file, storeError(err)
}

func (s *Store) ExpireFiles(ns string, cutoff time.Time) ([]store.FileMeta, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[store.FileMeta](s.pool.Query(ctx, `WITH expired AS (
		DELETE FROM buffer_files WHERE namespace = $1 AND received_ns <= $2 RETURNING received_ns, id, record
	) SELECT record FROM expired ORDER BY received_ns, id`, ns, cutoffNS(cutoff)))
}

func (s *Store) FilesUsage(ns string, cutoff time.Time) (count int, total uint64, err error) {
	ctx, cancel := queryContext()
	defer cancel()
	err = s.pool.QueryRow(ctx, `SELECT count(*), COALESCE(sum(quota_cost), 0)::bigint FROM buffer_files
		WHERE namespace = $1 AND received_ns > $2`, ns, cutoffNS(cutoff)).Scan(&count, &total)
	return count, total, err
}
