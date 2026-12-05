CREATE TABLE IF NOT EXISTS buffer_namespaces (
    name text PRIMARY KEY,
    state jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS buffer_devices (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    id text NOT NULL,
    record jsonb NOT NULL,
    PRIMARY KEY (namespace, id)
);

CREATE TABLE IF NOT EXISTS buffer_epochs (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    epoch bigint NOT NULL,
    record jsonb NOT NULL,
    PRIMARY KEY (namespace, epoch)
);

CREATE TABLE IF NOT EXISTS buffer_envelopes (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    recipient text NOT NULL,
    epoch bigint NOT NULL,
    sender text NOT NULL,
    record jsonb NOT NULL,
    PRIMARY KEY (namespace, recipient, epoch, sender)
);

CREATE TABLE IF NOT EXISTS buffer_clips (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    id text NOT NULL,
    received_ns bigint NOT NULL,
    seq bigint GENERATED ALWAYS AS IDENTITY,
    pinned boolean NOT NULL,
    sensitive_expiry_ns bigint,
    record jsonb NOT NULL,
    chunks bytea[] NOT NULL,
    PRIMARY KEY (namespace, id)
);

CREATE INDEX IF NOT EXISTS buffer_clips_feed ON buffer_clips (namespace, received_ns DESC, seq DESC);
CREATE INDEX IF NOT EXISTS buffer_clips_unpinned ON buffer_clips (namespace, received_ns DESC, seq DESC) WHERE NOT pinned;
CREATE INDEX IF NOT EXISTS buffer_clips_sensitive ON buffer_clips (namespace, sensitive_expiry_ns) WHERE sensitive_expiry_ns IS NOT NULL;

CREATE TABLE IF NOT EXISTS buffer_files (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    id text COLLATE "C" NOT NULL,
    received_ns bigint NOT NULL,
    quota_cost bigint NOT NULL,
    record jsonb NOT NULL,
    PRIMARY KEY (namespace, id)
);

CREATE INDEX IF NOT EXISTS buffer_files_feed ON buffer_files (namespace, received_ns DESC, id DESC);

CREATE TABLE IF NOT EXISTS buffer_refresh_families (
    id text PRIMARY KEY,
    namespace text NOT NULL,
    device_id text NOT NULL,
    revoked boolean NOT NULL,
    record jsonb NOT NULL
);

CREATE INDEX IF NOT EXISTS buffer_refresh_families_device ON buffer_refresh_families (namespace, device_id) WHERE NOT revoked;

CREATE TABLE IF NOT EXISTS buffer_refresh_tokens (
    hash text PRIMARY KEY,
    namespace text NOT NULL,
    family_id text NOT NULL,
    expires_ns bigint NOT NULL,
    used boolean NOT NULL,
    record jsonb NOT NULL
);

CREATE INDEX IF NOT EXISTS buffer_refresh_tokens_namespace ON buffer_refresh_tokens (namespace);
CREATE INDEX IF NOT EXISTS buffer_refresh_tokens_family ON buffer_refresh_tokens (family_id);
CREATE INDEX IF NOT EXISTS buffer_refresh_tokens_expiry ON buffer_refresh_tokens (expires_ns);

CREATE TABLE IF NOT EXISTS buffer_push_devices (
    device_id text PRIMARY KEY,
    user_id text NOT NULL,
    fcm_token text NOT NULL UNIQUE,
    files boolean NOT NULL,
    clips boolean NOT NULL,
    expires_at timestamptz NOT NULL
);

CREATE TABLE IF NOT EXISTS buffer_push_queue (
    namespace text NOT NULL REFERENCES buffer_namespaces (name) ON DELETE CASCADE,
    item_id text NOT NULL,
    kind text NOT NULL CHECK (kind IN ('file', 'clip')),
    device_id text NOT NULL REFERENCES buffer_push_devices (device_id) ON DELETE CASCADE,
    due_at timestamptz NOT NULL DEFAULT now(),
    created_at timestamptz NOT NULL DEFAULT now(),
    attempts integer NOT NULL DEFAULT 0,
    PRIMARY KEY (namespace, item_id, kind, device_id)
);

CREATE INDEX IF NOT EXISTS buffer_push_queue_due ON buffer_push_queue (due_at);
