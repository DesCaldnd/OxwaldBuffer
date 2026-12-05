/// Route paths and names (go_router). See UI_ARCHITECTURE.md.
abstract final class Routes {
  /// S01 — no namespaces yet.
  static const welcome = '/welcome';

  /// S02 → S04 add-namespace flow (full page compact / dialog page desktop).
  static const add = '/add';

  /// S05 (+ S07 waiting key) — inside the shell.
  static const home = '/';

  /// S08 — inside the shell (expanded shows it as the right panel on home).
  static const history = '/history';

  /// S16 «Файлы» — inside the shell (hidden for pre-v1.1 servers).
  static const files = '/files';

  /// S10 — inside the shell.
  static const devices = '/devices';

  /// S12 — inside the shell.
  static const settings = '/settings';
  static const account = '/account';
  static const login = '/login';

  /// S11 — `/namespaces/<id>`, inside the shell.
  static const namespaceSettings = '/namespaces/:id';
  static String namespaceSettingsOf(String id) => '/namespaces/$id';

  /// S09 — `/clip/<id>` (full page compact / 720 px dialog page desktop).
  static const clip = '/clip/:id';
  static String clipOf(String id) => '/clip/$id';
}
