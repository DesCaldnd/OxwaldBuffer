const bufferAppId = 'oxwald.buffer';
const bufferGroupScope = 'buffer:use';
const bufferScopes = [
  'openid',
  'profile',
  'email',
  'devices:read',
  'devices:write',
  'groups:read',
  'groups:write',
  'vault:read',
  'vault:write',
  'actions:invoke',
  'pulse:write',
];

const bufferHost = String.fromEnvironment(
  'OXWALD_BUFFER_HOST',
  defaultValue: 'oxwald.ru',
);
const bufferPort = int.fromEnvironment('OXWALD_BUFFER_PORT', defaultValue: 443);
const passIssuer = String.fromEnvironment(
  'OXWALD_PASS_ISSUER',
  defaultValue: 'https://oxwald.ru/pass',
);
