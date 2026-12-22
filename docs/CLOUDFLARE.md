# Políticas de Cloudflare

Configuración recomendada en el panel de Cloudflare para la zona del dominio.
El ingress del túnel vive versionado en este repo; lo que sigue son ajustes de
zona y Zero Trust que no están en `cloudflared/config.yml`.

## DNS y TLS

- `cfdi.<dominio>` y `cfdi-saas.<dominio>`: CNAME proxied (nube naranja) hacia
  `<UUID>.cfdargotunnel.com`. Nunca DNS-only.
- SSL/TLS: *Full (strict)*.
- *Always Use HTTPS* activado; TLS mínimo 1.2. HSTS opcional después de
  verificar todos los consumidores.
- No crear registros para el sandbox ni para administración.

## Access

| Aplicación | Dominio | Política |
| --- | --- | --- |
| CFDI API | `cfdi.<dominio>` | Self-hosted, Allow con **service token** únicamente |
| SaaS API | `cfdi-saas.<dominio>` | Sin aplicación de Access |
| Portal | `app.<dominio>` | Gestionado por Cloudflare Pages |

- Emite un service token por consumidor de `cfdi.<dominio>` para poder rotarlos
  por separado.
- Access es el filtro de borde; la autorización real sigue siendo
  `X-Internal-Token` por tenant en `pqf-cfdi`.
- No hay aplicación de Access para administración: eso va por loopback, túnel
  SSH o malla privada.

## WAF, rate limit y caché

- **Bypass de caché** para `cfdi.<dominio>` y `cfdi-saas.<dominio>`: son APIs
  JSON; nunca deben servirse desde caché.
- Desactivar Rocket Loader, Auto Minify y Email Obfuscation en esos hostnames.
- WAF y rate limiting según el plan contratado:
  - `cfdi.<dominio>`: más restrictivo; solo consumidores con service token.
  - `cfdi-saas.<dominio>`: límites por IP/ruta, en especial `/v1/auth/*` y
    `/v1/*`; límite de tamaño de body para `/v1/csd` y
    `/v1/portal/tenants/{id}/csd`.
- El backend también aplica límites propios (`CFDI_RATE_LIMIT_PER_MINUTE` y el
  rate limit por tenant del control-plane).
- No actives captura de cuerpos de request (Logpush/analítica) en rutas de CSD.

## Cloudflare Pages

- Proyecto del portal: dominio `app.<dominio>`.
- Variable de build: `API_ORIGIN=https://cfdi-saas.<dominio>`.
- Build command `pnpm build`, output `dist`.
- El proxy `/api` de Pages y la cookie de sesión deben probarse contra
  `cfdi-saas.<dominio>`.

## Riesgo de CSD en `cfdi-saas.<dominio>`

Cloudflare termina TLS y ve el material descifrado. En `cfdi-saas.<dominio>` se
acepta el riesgo para permitir la carga desde el portal y Odoo remoto:

- El ingress solo bloquea `/internal/`.
- `POST /v1/csd` y `POST /v1/portal/tenants/{id}/csd` son públicas y llegan al
  backend.
- Como alternativa privada se mantiene `scripts/upload-csd.sh` de
  `pqf-cfdi-saas-edge` contra `127.0.0.1:18080` o un túnel SSH/VPN.

En `cfdi.<dominio>` el CSD nunca se sube por el hostname público: el ingress
bloquea `POST /cfdi/emisor/csd` y `DELETE /cfdi/emisor`.

## Migración de `api.<dominio>` a `cfdi-saas.<dominio>`

Al cambiar el hostname del control-plane:

1. `cloudflared tunnel route dns pqf-cfdi cfdi-saas.<dominio>` y actualiza el
   `config.yml` de este repo (`cfdi-saas.REEMPLAZAR-DOMINIO`). Reinstala con
   `sudo ./scripts/install.sh`.
2. Actualiza `API_ORIGIN` en Cloudflare Pages a `https://cfdi-saas.<dominio>`.
3. Actualiza integradores, Odoo remoto y cualquier consumidor a la URL nueva.
4. Comprueba `/health`, `/internal/` (404) y `/v1/csd` (401/422) en
   `https://cfdi-saas.<dominio>`.
5. Mantén el CNAME `api.<dominio>` solo durante la transición y elimínalo
   cuando no queden consumidores. No hace falta una regla de ingress para el
   hostname viejo una vez retirado el DNS.

## Migración desde `pqf-cfdi-cloudflare` (deprecado)

El repo viejo describía dos túneles y un contenedor `cloudflared`. Si algo de
ese diseño sigue corriendo en la Pi, retíralo cuando el túnel de este repo
responda:

```bash
docker compose -f /opt/pqf-cfdi-cloudflare/docker-compose.yml \
  --project-directory /opt/pqf-cfdi-cloudflare down 2>/dev/null || true
sudo systemctl disable --now cloudflared-saas 2>/dev/null || true
sudo rm -f /etc/systemd/system/cloudflared-saas.service
sudo systemctl daemon-reload
cloudflared tunnel delete pqf-cfdi-saas
```
