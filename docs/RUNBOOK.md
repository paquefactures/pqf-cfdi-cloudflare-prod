# Runbook

## 0. Antes de empezar

Ten a mano:

- Dominio administrado en Cloudflare y acceso a Zero Trust.
- Acceso a la Raspberry Pi 4 de producción.
- Gestor de secretos para las credenciales del túnel.
- Los stacks `pqf-cfdi-edge` (`127.0.0.1:8000`) y `pqf-cfdi-saas-edge`
  (`127.0.0.1:18080`) desplegados o listos para desplegar.

## 1. Instalar `cloudflared` en el host

Instala una versión arm64 fijada (no uses el instalador que deja auto-update):

```bash
VERSION=<version-del-release>
curl -fsSL -o /tmp/cloudflared \
  "https://github.com/cloudflare/cloudflared/releases/download/${VERSION}/cloudflared-linux-arm64"
sudo install -m 0755 /tmp/cloudflared /usr/local/bin/cloudflared
cloudflared --version
```

## 2. Crear el túnel y el DNS

Un solo túnel (`pqf-cfdi`) sirve ambos hostnames. En un equipo con navegador (o
en la Pi con el enlace que imprime):

```bash
cloudflared tunnel login
cloudflared tunnel create pqf-cfdi
cloudflared tunnel route dns pqf-cfdi cfdi.<dominio>
cloudflared tunnel route dns pqf-cfdi cfdi-saas.<dominio>
```

Guarda `~/.cloudflared/<UUID>.json` como credencial del túnel y `cert.pem` en tu
gestor de secretos: `cert.pem` solo sirve para administrar el túnel y no debe
quedar en la Pi.

Si vienes del nombre anterior `api.<dominio>`, crea primero el CNAME de
`cfdi-saas.<dominio>`, migra Pages y consumidores, y elimina el registro viejo
cuando ya no reciba tráfico. El detalle está en
[`CLOUDFLARE.md`](CLOUDFLARE.md#migración-de-apidominio-a-cfdi-saasdominio).

## 3. Instalar la configuración y el servicio

```bash
sudo mkdir -p /opt && sudo chown "$USER" /opt
git clone https://git.lalocespedes.top/paquefactures/pqf-cfdi-cloudflare-prod.git \
  /opt/pqf-cfdi-cloudflare-prod
cd /opt/pqf-cfdi-cloudflare-prod
cp cloudflared/config.example.yml cloudflared/config.yml
chmod 600 cloudflared/config.yml
$EDITOR cloudflared/config.yml   # sustituye UUID y dominio
```

Instala como root:

```bash
sudo ./scripts/install.sh ~/.cloudflared/<UUID>.json
```

El script valida el ingress con `cloudflared tunnel ingress validate`, crea el
usuario de sistema `cloudflared`, deja `/etc/cloudflared/` en `0750
root:cloudflared`, instala `config.yml` y `credentials.json` en `0640`, instala
la unit y arranca `cloudflared.service`.

Comprueba:

```bash
systemctl status cloudflared --no-pager
journalctl -u cloudflared -n 50
cloudflared tunnel info pqf-cfdi
```

`cloudflared tunnel info` debe mostrar conexiones activas. Si el servicio no
arranca, revisa que el usuario `cloudflared` pueda leer `/etc/cloudflared/` y
que el UUID de `config.yml` coincida con el de la credencial.

## 4. Configurar Cloudflare Access

En Zero Trust → Access → Applications crea una aplicación self-hosted por
hostname:

| Aplicación | Dominio | Política |
| --- | --- | --- |
| CFDI API | `cfdi.<dominio>` | Allow solo con **service token** |
| SaaS API | `cfdi-saas.<dominio>` | Sin Access (API pública para integradores) |

No crees un hostname ni una aplicación de administración: esa operación va por
túnel SSH o malla privada al loopback de la Pi.

Crea el service token en Access → Service Auth y entrega
`CF-Access-Client-Id` / `CF-Access-Client-Secret` a cada consumidor de
`cfdi.<dominio>`; van junto con `X-Internal-Token`.

## 5. Policies de zona

Aplica TLS, WAF, rate limiting y reglas de caché según
[`CLOUDFLARE.md`](CLOUDFLARE.md). En particular:

- DNS proxied (nube naranja) para `cfdi.<dominio>` y `cfdi-saas.<dominio>`.
- SSL/TLS en *Full (strict)* y *Always Use HTTPS*.
- *Bypass cache* para ambos hostnames de API.
- WAF y rate limit activos según el plan.

## 6. Verificar el borde

```bash
# CFDI con headers de Access
curl -fsS https://cfdi.<dominio>/health \
  -H "CF-Access-Client-Id: $CF_ACCESS_CLIENT_ID" \
  -H "CF-Access-Client-Secret: $CF_ACCESS_CLIENT_SECRET"

# Debe responder 404, no 401/200:
curl -i https://cfdi.<dominio>/internal/tenants \
  -H "CF-Access-Client-Id: $CF_ACCESS_CLIENT_ID" \
  -H "CF-Access-Client-Secret: $CF_ACCESS_CLIENT_SECRET"

# SaaS por el mismo túnel (sin Access, API pública):
curl -fsS https://cfdi-saas.<dominio>/health
curl -i https://cfdi-saas.<dominio>/internal/  # debe responder 404

# CSD en cfdi-saas debe llegar al backend (401/422, no 404):
curl -i -X POST https://cfdi-saas.<dominio>/v1/csd
```

## 7. Rotación de credenciales del túnel

1. Crea un túnel nuevo con `cloudflared tunnel create`.
2. Actualiza el CNAME de ambos hostnames al túnel nuevo (o usa
   `cloudflared tunnel route dns`).
3. Instala la credencial nueva con `sudo ./scripts/install.sh <ruta>`.
4. Verifica el borde y elimina el túnel viejo con
   `cloudflared tunnel delete <nombre-viejo>`.

## 8. Recuperación de la Pi

1. Restaura `/etc/cloudflared/config.yml` y `/etc/cloudflared/credentials.json`
   desde el gestor de secretos (o desde este repo + la credencial).
2. Ejecuta `sudo ./scripts/install.sh` sin argumento de credenciales si ya
   restauraste `credentials.json`.
3. Verifica DNS y Access: con el mismo UUID no hay cambios en Cloudflare.

Si se perdió la credencial, crea un túnel nuevo y actualiza DNS; los
consumidores no cambian.

## 9. Diagnóstico

| Síntoma | Revisa |
| --- | --- |
| 502/1033 en Cloudflare | `cloudflared` caído o el stack de origen unhealthy |
| 403 de Cloudflare en `cfdi` | headers de Access ausentes o token retirado |
| 404 en todos los paths | hostname/UUID mal en `config.yml` o DNS apunta a otro túnel |
| 404 en `/internal/` | correcto: regla de bloqueo del ingress |
| 404 en CSD de `cfdi-saas` | falta la regla de `cfdi-saas.<dominio>` o el origen `127.0.0.1:18080` no responde |
| El servicio no arranca | `journalctl -u cloudflared -n 100`; permisos de `/etc/cloudflared` |
