# Práctica 3.2 — WordPress con Docker y Docker Compose

- **Repositorio de entrega** — [Nasvil-exp/Practica3.2](https://github.com/Nasvil-exp/Practica3.2)
- **WordPress publicado** — [Práctica 3.2 · WordPress](https://wordpress32.34-206-165-128.nip.io/)
- **Enunciado** — [Despliegue de WordPress con Docker y Docker Compose](https://josejuansanchez.org/iaw/practica-wordpress-docker/index.html)

En esta práctica he montado un WordPress con Docker Compose y lo he publicado por HTTPS con Let’s Encrypt. Hice las comprobaciones en la terminal integrada de Visual Studio Code y recorté las capturas al área de la terminal. Para el arranque por HTTP y la emisión de pruebas guardé la salida en dos registros, que después abrí en esa terminal.

## 1. Instancia EC2 y Docker

Usé la misma instancia EC2 que tenía de las prácticas anteriores. Es una `t3.large` con un disco de 30 GB, por encima del tamaño recomendado en el enunciado. Consulté los metadatos de AWS para comprobar la IP pública, `34.206.165.128`. Docker ya estaba instalado, así que comprobé las versiones de Docker y Compose antes de empezar.

También consulté con `dig` el dominio `wordpress32.34-206-165-128.nip.io` y comprobé que apuntaba a la IP de mi instancia.

![IP pública de EC2, disco, versiones de Docker y resolución DNS](capturas/01-ec2-docker.png)

## 2. Configuración de Docker Compose

Creé el proyecto `practica32` con sus propios contenedores, redes y volúmenes. Usé las cuatro imágenes que pide el enunciado. Validé el YAML con `docker compose config --quiet` y usé los listados de imágenes y redes para revisar el resultado. [Archivo docker-compose.yml](docker-compose.yml)

| Servicio | Cómo lo configuré |
| --- | --- |
| `wordpress` | Usé `bitnami/wordpress:latest`. Puse `mysql` como servidor de base de datos y guardé la instalación en `wordpress_data`. El puerto 8080 del contenedor queda disponible en `127.0.0.1:18082` para las pruebas. |
| `mysql` | Usé `mysql:8.4` y guardé la base de datos en `mysql_data`. El puerto 3306 está disponible dentro de Docker y no lo publiqué en la instancia. |
| `phpmyadmin` | Usé `phpmyadmin/phpmyadmin:latest` y asigné `PMA_HOST=mysql` para que se conectara a la base de datos de la práctica. Publiqué su interfaz en `127.0.0.1:8082`. |
| `https-portal` | Usé `steveltn/https-portal:1` y envié el tráfico del dominio a `http://wordpress:8080`. Publiqué sus puertos en `127.0.0.1:18083` y `127.0.0.1:18444` y guardé sus certificados en `https_portal_data`. |

Seguí el esquema de redes del enunciado. Dejé MySQL solo en la red interna `backend-network` y HTTPS-PORTAL solo en `frontend-network`. Conecté WordPress y phpMyAdmin a ambas redes para que pudieran atender peticiones web y acceder a MySQL. Usé MySQL, que es la imagen indicada en la lista del enunciado, aunque en el dibujo aparezca MariaDB.

Puse `restart: unless-stopped` en los cuatro servicios. Con `depends_on` hice que WordPress y phpMyAdmin esperasen a que el `healthcheck` de MySQL pudiera ejecutar `SELECT 1` por TCP. HTTPS-PORTAL se inicia después de WordPress. Guardé los datos de conexión y las credenciales en mi `.env` local y dejé una plantilla con las contraseñas vacías. [Plantilla .env.example](.env.example)

![Validación del Compose y listado de sus imágenes y redes](capturas/02-compose.png)

## 3. Primer arranque y comprobaciones por HTTP

Primero arranqué MySQL, WordPress y phpMyAdmin. Dejé el nombre canónico de WordPress vacío durante la prueba para poder abrirlo por HTTP en el navegador.

```bash
WORDPRESS_HOSTNAME= WORDPRESS_ENABLE_HTTPS=no docker compose up -d mysql wordpress phpmyadmin
docker compose ps
```

Abrí los dos servicios desde la instancia en `http://127.0.0.1:18082/` y `http://127.0.0.1:8082/`. Los dos devolvieron HTTP 200. Usé puertos locales para que phpMyAdmin quedara accesible por SSH sin abrir otro puerto público en AWS. Desde mi equipo puedo acceder mediante un túnel a la IP que obtuve en el primer paso.

```bash
ssh -N -L 18082:127.0.0.1:18082 -L 8082:127.0.0.1:8082 ubuntu@34.206.165.128
```

![Primer arranque y respuestas HTTP de WordPress y phpMyAdmin](capturas/03-acceso-http.png)

![WordPress en el navegador antes de activar HTTPS](capturas/03a-wordpress-http.png)

![Pantalla de acceso de phpMyAdmin](capturas/03b-phpmyadmin.png)

## 4. Certificado de pruebas

Apache ya atendía los puertos públicos 80 y 443 en esta instancia. Añadí un host virtual HTTP para mi nuevo dominio y compartí el directorio de retos HTTP-01 con HTTPS-PORTAL. De esta forma, Let’s Encrypt pudo acceder al reto por el puerto 80 mientras el contenedor usaba sus puertos locales. [Configuración de Apache](apache/)

```bash
domain=wordpress32.34-206-165-128.nip.io
sudo install -d -m 0755 /var/www/wordpress32-acme/.well-known/acme-challenge
sudo install -m 0644 "apache/$domain.conf" /etc/apache2/sites-available/
sudo a2ensite "$domain.conf"
sudo apache2ctl configtest
sudo systemctl reload apache2

HTTPS_STAGE=staging docker compose up -d --no-deps https-portal
docker compose logs https-portal
```

Comprobé con OpenSSL que el certificado se había emitido para el dominio y que el emisor era el de pruebas. Para esa comprobación local utilicé `curl -k` porque el certificado de `staging` no es de confianza pública.

![Emisión del certificado de pruebas y acceso a WordPress a través de HTTPS-PORTAL](capturas/04-staging.png)

## 5. Puesta en producción

Después pasé HTTPS-PORTAL a `production` y pedí con Certbot el certificado que usa Apache para el dominio público. HTTPS-PORTAL obtuvo su propio certificado para la conexión entre Apache y el contenedor. Antes de activar el host HTTPS de Apache, comprobé que el proxy respondía con un certificado de producción válido.

```bash
HTTPS_STAGE=production docker compose up -d --no-deps https-portal
sudo certbot certonly --webroot -w /var/www/wordpress32-acme -d "$domain"
```

Ajusté `WP_HOME` y `WP_SITEURL` porque WordPress ya había guardado la configuración de la prueba HTTP en su volumen. Así, los enlaces de la web y del panel apuntan al dominio nuevo por HTTPS.

```bash
WORDPRESS_ENABLE_HTTPS=yes docker compose up -d --no-deps wordpress
docker compose exec -T wordpress sh -ec '
  wp_path=/opt/bitnami/wordpress
  config="$wp_path/wp-config.php"
  mode=$(stat -Lc "%a" "$config")
  trap "chmod $mode \"$config\"" EXIT
  chmod u+w "$config"
  wp --path="$wp_path" config set WP_HOME "$1"
  wp --path="$wp_path" config set WP_SITEURL "$1"
' sh "https://$domain"
```

Por último, activé el host virtual HTTPS del nuevo WordPress. Apache verifica el certificado de HTTPS-PORTAL y el contenedor reenvía las peticiones a WordPress. Dejé la renovación del certificado público a cargo de Certbot e instalé un script que recarga Apache cuando se renueva el certificado de este dominio.

```text
Navegador → Apache :443 → HTTPS-PORTAL :18444 → WordPress :8080
```

```bash
sudo install -m 0644 "apache/$domain-ssl.conf" /etc/apache2/sites-available/
sudo a2ensite "$domain-ssl.conf"
sudo apache2ctl configtest
sudo systemctl reload apache2
sudo install -m 0755 apache/recargar-tras-renovar.sh \
  /etc/letsencrypt/renewal-hooks/deploy/reload-wordpress32-apache
```

Comprobé que el dominio devolvía un `301` por HTTP y que la web y el panel de acceso cargaban por HTTPS. Volví a comprobar el WordPress de la 1.6 y el PrestaShop de la 3.1. Los tres sitios devolvieron un `200` por HTTPS.

Probé también la renovación del certificado público con `sudo certbot renew --dry-run --cert-name "$domain"`. La simulación terminó correctamente.

![Servicios en producción, certificados TLS y comprobación de las tres prácticas](capturas/05-produccion.png)

## 6. Resultado en el navegador

Abrí el dominio público en el navegador y comprobé que cargaba el WordPress de la práctica por HTTPS. [Abrir WordPress](https://wordpress32.34-206-165-128.nip.io/)

![Portada del WordPress de la práctica 3.2 publicada por HTTPS](capturas/06-wordpress-https.png)
