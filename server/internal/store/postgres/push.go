package postgres

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
)

var _ store.PushStore = (*Store)(nil)

func (s *Store) RegisterPush(reg store.PushRegistration) error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if reg.Token == "" {
			_, err := tx.Exec(ctx, `DELETE FROM buffer_push_devices WHERE device_id = $1 AND user_id = $2`, reg.DeviceID, reg.UserID)
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM buffer_push_devices WHERE fcm_token = $1 AND device_id <> $2`, reg.Token, reg.DeviceID); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO buffer_push_devices (device_id, user_id, fcm_token, files, clips, expires_at)
			VALUES ($1, $2, $3, $4, $5, now() + interval '35 days') ON CONFLICT (device_id) DO UPDATE SET
			user_id = EXCLUDED.user_id, fcm_token = EXCLUDED.fcm_token, files = EXCLUDED.files, clips = EXCLUDED.clips,
			expires_at = EXCLUDED.expires_at`, reg.DeviceID, reg.UserID, reg.Token, reg.Files, reg.Clips)
		return err
	})
}

func queueReceipt(ctx context.Context, tx pgx.Tx, ns, id, kind, sender string) error {
	_, err := tx.Exec(ctx, `INSERT INTO buffer_push_queue (namespace, item_id, kind, device_id)
		SELECT $1, $2, $3, p.device_id FROM buffer_push_devices p
		JOIN buffer_devices d ON d.id = p.device_id AND d.namespace = $1
		WHERE p.device_id <> $4 AND p.expires_at > now() AND d.record->>'UserID' = p.user_id
		AND NOT coalesce((d.record->>'Revoked')::boolean, false)
		AND (($3 = 'file' AND p.files) OR ($3 = 'clip' AND p.clips))
		ON CONFLICT DO NOTHING`, ns, id, kind, sender)
	return err
}

func (s *Store) ClaimPushes() ([]store.PendingPush, error) {
	ctx, cancel := queryContext()
	defer cancel()
	rows, err := s.pool.Query(ctx, `WITH desired AS (
		SELECT q.namespace, q.item_id, q.kind, q.device_id, p.fcm_token FROM buffer_push_queue q
		JOIN buffer_push_devices p USING (device_id)
		JOIN buffer_devices d ON d.namespace = q.namespace AND d.id = q.device_id
		WHERE q.due_at <= now() AND q.created_at > now() - interval '1 day' AND p.expires_at > now()
		AND d.record->>'UserID' = p.user_id AND NOT coalesce((d.record->>'Revoked')::boolean, false)
		AND ((q.kind = 'file' AND p.files AND EXISTS (SELECT 1 FROM buffer_files f WHERE f.namespace = q.namespace AND f.id = q.item_id))
			OR (q.kind = 'clip' AND p.clips AND EXISTS (SELECT 1 FROM buffer_clips c WHERE c.namespace = q.namespace AND c.id = q.item_id)))
		ORDER BY q.due_at LIMIT 10 FOR UPDATE OF q SKIP LOCKED
	) UPDATE buffer_push_queue q SET due_at = now() + interval '3 minutes', attempts = q.attempts + 1
	FROM desired WHERE (q.namespace, q.item_id, q.kind, q.device_id) = (desired.namespace, desired.item_id, desired.kind, desired.device_id)
	RETURNING q.namespace, q.item_id, q.kind, q.device_id, desired.fcm_token, q.attempts`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowToStructByPos[store.PendingPush])
}

func (s *Store) FinishPush(item store.PendingPush, retry time.Duration, invalidToken bool) error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if invalidToken {
			if _, err := tx.Exec(ctx, `DELETE FROM buffer_push_devices WHERE device_id = $1 AND fcm_token = $2`, item.DeviceID, item.Token); err != nil {
				return err
			}
		}
		if retry > 0 {
			_, err := tx.Exec(ctx, `UPDATE buffer_push_queue SET due_at = now() + $6 * interval '1 second'
				WHERE namespace = $1 AND item_id = $2 AND kind = $3 AND device_id = $4 AND attempts = $5`,
				item.Namespace, item.ItemID, item.Kind, item.DeviceID, item.Attempt, int64(retry/time.Second))
			return err
		}
		_, err := tx.Exec(ctx, `DELETE FROM buffer_push_queue WHERE namespace = $1 AND item_id = $2 AND kind = $3 AND device_id = $4 AND attempts = $5`,
			item.Namespace, item.ItemID, item.Kind, item.DeviceID, item.Attempt)
		return err
	})
}

func (s *Store) SweepPushes() error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM buffer_push_devices WHERE expires_at <= now()`); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `DELETE FROM buffer_push_queue WHERE created_at <= now() - interval '1 day'`)
		return err
	})
}
