# PQF CFDI Cloudflare Prod

Configuración del borde Cloudflare de la Raspberry Pi 4 de producción. Un solo
túnel saliente, gestionado localmente y corrido en el host con `systemd`, sirve
los hostnames de los dos stacks de la Pi sin abrir puertos en LAN ni Internet.

```
Internet
   │
Cloudflare (TLS, WAF, Access por hostname)
   │ un solo túnel saliente
   ▼
cloudflared (host, systemd, /etc/cloudflared/config.yml)
   ├─ cfdi.<dominio>       ──▶ 127.0.0.1:8000  ──▶ cfdi        (pqf-cfdi-edge)
   └─ cfdi-saas.<dominio>  ──▶ 127.0.0.1:18080 ──▶ saas-local-proxy
                                                              └──▶ saas-api (pqf-cfdi-saas-edge)
```

Este repositorio contiene **solo** configuración, unidad systemd, script de
instalación y runbooks del túnel. No incluye credenciales, `cert.pem`, el
binario `cloudflared` ni contenedores: el proxy `saas-local-proxy` vive en
`pqf-cfdi-saas-edge` y los stacks de aplicación siguen siendo dueños de sus
puertos de loopback. El repo histórico `pqf-cfdi-cloudflare` está deprecado y
no se usa.

## Hostnames

| Hostname | Origen loopback | Stack dueño | Cloudflare Access |
| --- | --- | --- | --- |
| `cfdi.<dominio>` | `127.0.0.1:8000` | `pqf-cfdi-edge` | service token (M2M) |
| `cfdi-saas.<dominio>` | `127.0.0.1:18080` | `pqf-cfdi-saas-edge` | sin Access (API pública) |
| `app.<dominio>` | Cloudflare Pages | portal | según Pages |

El ingress bloquea `/internal/` en ambos hostnames. En `cfdi.<dominio>` además
bloquea la escritura de CSD (`POST /cfdi/emisor/csd` y `DELETE /cfdi/emisor`).
En `cfdi-saas.<dominio>` las rutas de CSD son públicas por decisión aceptada del
control-plane; ver [`docs/CLOUDFLARE.md`](docs/CLOUDFLARE.md).

## Contenido

- [`cloudflared/config.example.yml`](cloudflared/config.example.yml): plantilla
  de ingress para `/etc/cloudflared/config.yml`.
- [`systemd/cloudflared.service`](systemd/cloudflared.service): unit de sistema
  con usuario dedicado y hardening básico.
- [`scripts/install.sh`](scripts/install.sh): valida la config, crea el usuario
  `cloudflared`, instala config/credenciales/unit y arranca el servicio.
- [`docs/RUNBOOK.md`](docs/RUNBOOK.md): alta del túnel, DNS, instalación,
  verificación, recuperación y diagnóstico.
- [`docs/CLOUDFLARE.md`](docs/CLOUDFLARE.md): políticas de Access, TLS, WAF,
  caché, Pages y riesgo de CSD.

## Requisitos

- Raspberry Pi 4 con los stacks `pqf-cfdi-edge` y `pqf-cfdi-saas-edge`
  desplegados (el túnel puede instalarse antes; los orígenes deben responder en
  `127.0.0.1:8000` y `127.0.0.1:18080`).
- `cloudflared` arm64 instalado en `/usr/local/bin/cloudflared` con versión
  fijada.
- Dominio en Cloudflare con acceso a Zero Trust.
- Un túnel (`pqf-cfdi`) y credenciales `<UUID>.json` guardadas en el gestor de
  secretos.

## Puesta en marcha

```bash
git clone https://git.lalocespedes.top/paquefactures/pqf-cfdi-cloudflare-prod.git \
  /opt/pqf-cfdi-cloudflare-prod
cd /opt/pqf-cfdi-cloudflare-prod
cp cloudflared/config.example.yml cloudflared/config.yml
chmod 600 cloudflared/config.yml
$EDITOR cloudflared/config.yml   # UUID y dominio
sudo ./scripts/install.sh ~/.cloudflared/<UUID>.json
```

El alta completa del túnel, DNS, Access y pruebas está en
[`docs/RUNBOOK.md`](docs/RUNBOOK.md).

## Operación

```bash
systemctl status cloudflared --no-pager
journalctl -u cloudflared -n 100
cloudflared tunnel info pqf-cfdi
curl -fsS https://cfdi-saas.<dominio>/health
```

Cambios de ingress: edita `cloudflared/config.yml`, valida con
`cloudflared tunnel --config cloudflared/config.yml ingress validate` y vuelve a
ejecutar `sudo ./scripts/install.sh`. La configuración siempre se versiona aquí;
no se edita solo en el panel de Cloudflare.
