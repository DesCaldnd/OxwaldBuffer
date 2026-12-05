// Package postgres stores Buffer state in a separate PostgreSQL database.
package postgres

import (
	"context"
	_ "embed"
	"errors"
	"fmt"
	"math"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"buffer/server/internal/store"
)

//go:embed schema.sql
var schema string

// Store implements the Buffer persistence contract using a connection pool.
type Store struct {
	pool *pgxpool.Pool
}

var _ store.Store = (*Store)(nil)

// Open verifies connectivity and applies the initial schema atomically.
func Open(ctx context.Context, dsn string) (*Store, error) {
	config, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, errors.New("invalid PostgreSQL connection configuration")
	}
	pool, err := pgxpool.NewWithConfig(ctx, config)
	if err != nil {
		return nil, fmt.Errorf("create PostgreSQL pool: %w", err)
	}
	err = pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(2731696868129040442)`); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, schema, pgx.QueryExecModeSimpleProtocol)
		return err
	})
	if err != nil {
		pool.Close()
		return nil, fmt.Errorf("initialize PostgreSQL store: %w", err)
	}
	return &Store{pool: pool}, nil
}

func (s *Store) Close() error {
	s.pool.Close()
	return nil
}

func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

func queryContext() (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), 25*time.Second)
}

func storeError(err error) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return store.ErrNotFound
	}
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return store.ErrExists
	}
	return err
}

func collect[T any](rows pgx.Rows, err error) ([]T, error) {
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[T])
}

func cutoffNS(t time.Time) int64 {
	if t.IsZero() {
		return math.MinInt64
	}
	return t.UnixNano()
}

func ensureNamespace(ctx context.Context, tx pgx.Tx, ns string) error {
	_, err := tx.Exec(ctx, `INSERT INTO buffer_namespaces (name, state) VALUES ($1, $2) ON CONFLICT DO NOTHING`, ns, store.NamespaceState{Name: ns})
	return err
}

func (s *Store) namespaceWrite(ns string, fn func(context.Context, pgx.Tx) error) error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := ensureNamespace(ctx, tx, ns); err != nil {
			return err
		}
		var locked string
		if err := tx.QueryRow(ctx, `SELECT name FROM buffer_namespaces WHERE name = $1 FOR UPDATE`, ns).Scan(&locked); err != nil {
			return err
		}
		return fn(ctx, tx)
	})
}

func (s *Store) GetNamespace(ns string) (store.NamespaceState, error) {
	ctx, cancel := queryContext()
	defer cancel()
	state := store.NamespaceState{Name: ns}
	err := s.pool.QueryRow(ctx, `SELECT state FROM buffer_namespaces WHERE name = $1`, ns).Scan(&state)
	if errors.Is(err, pgx.ErrNoRows) {
		return state, nil
	}
	return state, err
}

func (s *Store) PutNamespace(state store.NamespaceState) error {
	ctx, cancel := queryContext()
	defer cancel()
	_, err := s.pool.Exec(ctx, `INSERT INTO buffer_namespaces (name, state) VALUES ($1, $2)
		ON CONFLICT (name) DO UPDATE SET state = EXCLUDED.state`, state.Name, state)
	return err
}

func (s *Store) ListNamespaces() ([]string, error) {
	ctx, cancel := queryContext()
	defer cancel()
	return collect[string](s.pool.Query(ctx, `SELECT name FROM buffer_namespaces ORDER BY name COLLATE "C"`))
}

func (s *Store) DeleteNamespace(ns string) error {
	ctx, cancel := queryContext()
	defer cancel()
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM buffer_namespaces WHERE name = $1`, ns); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM buffer_refresh_tokens WHERE namespace = $1`, ns); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `DELETE FROM buffer_refresh_families WHERE namespace = $1`, ns)
		return err
	})
}
