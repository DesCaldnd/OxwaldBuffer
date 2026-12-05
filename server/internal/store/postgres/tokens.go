package postgres

import (
	"time"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
)

func (s *Store) CreateFamily(family store.Family) error {
	ctx, cancel := queryContext()
	defer cancel()
	_, err := s.pool.Exec(ctx, `INSERT INTO buffer_refresh_families (id, namespace, device_id, revoked, record)
		VALUES ($1, $2, $3, $4, $5)`, family.ID, family.Namespace, family.DeviceID, family.Revoked, family)
	return storeError(err)
}

func (s *Store) GetFamily(id string) (store.Family, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var family store.Family
	var revoked bool
	err := s.pool.QueryRow(ctx, `SELECT record, revoked FROM buffer_refresh_families WHERE id = $1`, id).Scan(&family, &revoked)
	family.Revoked = revoked
	return family, storeError(err)
}

func (s *Store) RevokeFamily(id string) error {
	ctx, cancel := queryContext()
	defer cancel()
	var revoked string
	return storeError(s.pool.QueryRow(ctx, `UPDATE buffer_refresh_families SET revoked = TRUE WHERE id = $1 RETURNING id`, id).Scan(&revoked))
}

func (s *Store) RevokeDeviceFamilies(ns, deviceID, except string) ([]string, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[string](s.pool.Query(ctx, `WITH revoked AS (
		UPDATE buffer_refresh_families SET revoked = TRUE WHERE namespace = $1 AND device_id = $2 AND id <> $3 AND NOT revoked RETURNING id
	) SELECT id FROM revoked ORDER BY id COLLATE "C"`, ns, deviceID, except))
}

func (s *Store) PutRefreshToken(token store.RefreshToken) error {
	ctx, cancel := queryContext()
	defer cancel()
	_, err := s.pool.Exec(ctx, `INSERT INTO buffer_refresh_tokens (hash, namespace, family_id, expires_ns, used, record)
		VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (hash) DO UPDATE SET namespace = EXCLUDED.namespace,
		family_id = EXCLUDED.family_id, expires_ns = EXCLUDED.expires_ns, used = EXCLUDED.used, record = EXCLUDED.record`,
		token.Hash, token.Namespace, token.FamilyID, token.ExpiresAt.UnixNano(), token.Used, token)
	return err
}

func (s *Store) UseRefreshToken(hash string) (store.RefreshToken, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var token store.RefreshToken
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, `SELECT record, used FROM buffer_refresh_tokens WHERE hash = $1 FOR UPDATE`, hash).Scan(&token, &token.Used); err != nil {
			return storeError(err)
		}
		if token.Used {
			return nil
		}
		_, err := tx.Exec(ctx, `UPDATE buffer_refresh_tokens SET used = TRUE WHERE hash = $1`, hash)
		return err
	})
	return token, err
}

func (s *Store) DeleteExpiredTokens(now time.Time) error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		families, err := collect[string](tx.Query(ctx, `WITH expired AS (
			DELETE FROM buffer_refresh_tokens WHERE expires_ns < $1 RETURNING family_id
		) SELECT DISTINCT family_id FROM expired`, now.UnixNano()))
		if err != nil || len(families) == 0 {
			return err
		}
		_, err = tx.Exec(ctx, `DELETE FROM buffer_refresh_families f WHERE f.id = ANY($1)
			AND NOT EXISTS (SELECT 1 FROM buffer_refresh_tokens t WHERE t.family_id = f.id)`, families)
		return err
	})
}
