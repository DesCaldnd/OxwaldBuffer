package postgres

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
)

func (s *Store) GetDevice(ns, id string) (store.Device, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return getDevice(ctx, s.pool, ns, id)
}

func getDevice(ctx context.Context, db interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, ns, id string) (store.Device, error) {
	var device store.Device
	err := db.QueryRow(ctx, `SELECT record FROM buffer_devices WHERE namespace = $1 AND id = $2`, ns, id).Scan(&device)
	return device, storeError(err)
}

func (s *Store) ListDevices(ns string) ([]store.Device, error) {
	ctx, cancel := queryContext()
	defer cancel()
	devices, err := collect[store.Device](s.pool.Query(ctx, `SELECT record FROM buffer_devices WHERE namespace = $1`, ns))
	store.SortDevices(devices)
	return devices, err
}

func putDevice(ctx context.Context, tx pgx.Tx, device store.Device) error {
	_, err := tx.Exec(ctx, `INSERT INTO buffer_devices (namespace, id, record) VALUES ($1, $2, $3)
		ON CONFLICT (namespace, id) DO UPDATE SET record = EXCLUDED.record`, device.Namespace, device.ID, device)
	return err
}

func (s *Store) PutDevice(device store.Device) error {
	return s.namespaceWrite(device.Namespace, func(ctx context.Context, tx pgx.Tx) error {
		return putDevice(ctx, tx, device)
	})
}

func raiseKeyEpoch(ctx context.Context, tx pgx.Tx, ns, deviceID string, epoch uint32) error {
	device, err := getDevice(ctx, tx, ns, deviceID)
	if errors.Is(err, store.ErrNotFound) {
		return nil
	}
	if err != nil || device.KeyEpoch >= epoch {
		return err
	}
	device.KeyEpoch = epoch
	return putDevice(ctx, tx, device)
}

func (s *Store) CreateEpoch(epoch store.Epoch, envelopes []store.Envelope) error {
	return s.namespaceWrite(epoch.Namespace, func(ctx context.Context, tx pgx.Tx) error {
		var state store.NamespaceState
		if err := tx.QueryRow(ctx, `SELECT state FROM buffer_namespaces WHERE name = $1`, epoch.Namespace).Scan(&state); err != nil {
			return err
		}
		if err := store.CheckNextEpoch(state.CurrentEpoch, epoch.Epoch); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO buffer_epochs (namespace, epoch, record) VALUES ($1, $2, $3)`, epoch.Namespace, epoch.Epoch, epoch); err != nil {
			return err
		}
		state.CurrentEpoch, state.RotationRequired = epoch.Epoch, false
		if _, err := tx.Exec(ctx, `UPDATE buffer_namespaces SET state = $1 WHERE name = $2`, state, epoch.Namespace); err != nil {
			return err
		}
		if err := raiseKeyEpoch(ctx, tx, epoch.Namespace, epoch.CreatedBy, epoch.Epoch); err != nil {
			return err
		}
		return putEnvelopes(ctx, tx, epoch.Namespace, envelopes)
	})
}

func (s *Store) GetEpoch(ns string, number uint32) (store.Epoch, error) {
	ctx, cancel := queryContext()
	defer cancel()
	var epoch store.Epoch
	err := s.pool.QueryRow(ctx, `SELECT record FROM buffer_epochs WHERE namespace = $1 AND epoch = $2`, ns, number).Scan(&epoch)
	return epoch, storeError(err)
}

func (s *Store) ListEpochs(ns string) ([]store.Epoch, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[store.Epoch](s.pool.Query(ctx, `SELECT record FROM buffer_epochs WHERE namespace = $1 ORDER BY epoch`, ns))
}

func putEnvelopes(ctx context.Context, tx pgx.Tx, ns string, envelopes []store.Envelope) error {
	for _, envelope := range envelopes {
		if _, err := tx.Exec(ctx, `INSERT INTO buffer_envelopes (namespace, recipient, epoch, sender, record)
			VALUES ($1, $2, $3, $4, $5) ON CONFLICT (namespace, recipient, epoch, sender) DO UPDATE SET record = EXCLUDED.record`,
			ns, envelope.Recipient, envelope.Epoch, envelope.Sender, envelope); err != nil {
			return err
		}
		if err := raiseKeyEpoch(ctx, tx, ns, envelope.Recipient, envelope.Epoch); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) PutEnvelopes(ns string, envelopes []store.Envelope) error {
	if len(envelopes) == 0 {
		return nil
	}
	return s.namespaceWrite(ns, func(ctx context.Context, tx pgx.Tx) error {
		return putEnvelopes(ctx, tx, ns, envelopes)
	})
}

func (s *Store) ListEnvelopes(ns, recipient string, minEpoch uint32) ([]store.Envelope, error) {
	ctx, cancel := queryContext()
	defer cancel()
	envelopes, err := collect[store.Envelope](s.pool.Query(ctx, `SELECT record FROM buffer_envelopes
		WHERE namespace = $1 AND recipient = $2 AND epoch >= $3`, ns, recipient, minEpoch))
	store.SortEnvelopes(envelopes)
	return envelopes, err
}

func (s *Store) DeleteEnvelopes(ns, recipient string) error {
	ctx, cancel := queryContext()
	defer cancel()
	_, err := s.pool.Exec(ctx, `DELETE FROM buffer_envelopes WHERE namespace = $1 AND recipient = $2`, ns, recipient)
	return err
}

func (s *Store) DeleteEnvelopesBelow(ns string, epoch uint32) (int, error) {
	ctx, cancel := queryContext()
	defer cancel()
	result, err := s.pool.Exec(ctx, `DELETE FROM buffer_envelopes WHERE namespace = $1 AND epoch < $2`, ns, epoch)
	return int(result.RowsAffected()), err
}
