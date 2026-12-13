# Práctica 3.2 · WordPress con Docker Compose

Monté WordPress y phpMyAdmin con Docker Compose. Probé los dos por HTTP y después publiqué WordPress por HTTPS. [Enunciado de la práctica](https://josejuansanchez.org/iaw/practica-wordpress-docker/index.html)

## 1. Conectarme a EC2 y preparar el repositorio

En AWS comprobé que el grupo de seguridad permitía SSH (22) desde mi IP y HTTP (80) y HTTPS (443) para la web.

En **Visual Studio Code**, abro **Terminal → New Terminal**. Si aparece `PS>`, entro por SSH desde esa terminal integrada.

~~~powershell
ssh Docker-Despliegue
~~~

Si todavía no tengo el alias, abro PowerShell en la carpeta de la clave y uso `ssh -i .\vockey.pem ubuntu@IP_PUBLICA`. Sustituyo `IP_PUBLICA` por la IP de mi EC2. Si ya estoy en una ventana **SSH: Docker-Despliegue**, empiezo directamente con los bloques de Ubuntu.

**A partir de aquí, todos los bloques Bash van en la terminal integrada de VS Code, dentro de Ubuntu.** Mantengo la misma sesión para conservar variables como `$ip` y `$domain`.

<details>
<summary>En EC2 · Instalar Docker y Compose si faltan</summary>

En mi instancia ya los tenía instalados. Si uso una instancia nueva, ejecuto este bloque y vuelvo a conectarme por SSH para aplicar el grupo `docker`.

~~~bash
sudo apt update
sudo apt install -y wget ca-certificates
wget -O ~/install_docker.sh https://gist.githubusercontent.com/josejuansanchez/0c7f9f6e9b8ac8b3681ec75aadacbee4/raw/5f7c2b3abd51eea3b9b7270a9309843ba3db1f9e/install_docker.sh
chmod +x ~/install_docker.sh
sudo ~/install_docker.sh
~~~

Después cierro esa sesión con `exit`, vuelvo a conectar desde VS Code y compruebo `docker compose version`.

</details>

**En EC2 ·** Instalo las herramientas y entro en el repositorio.

~~~bash
sudo apt update
sudo apt install -y git curl dnsutils apache2 certbot ca-certificates openssl nano
if [ ! -d "$HOME/Practica3.2/.git" ]; then
  git clone https://github.com/Nasvil-exp/Practica3.2.git "$HOME/Practica3.2"
fi
cd "$HOME/Practica3.2"
pwd
~~~

![Conexión a EC2 y versiones de Docker y Compose](capturas/01-ec2-docker.png)

## 2. Obtener el dominio y configurar Compose

**Datos de EC2 ·** Consulto los metadatos, guardo la IP en `$ip` y preparo el dominio de WordPress en `$domain`.

~~~bash
imds=http://169.254.169.254/latest
token=$(curl -fsS -X PUT "$imds/api/token" -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
for field in instance-type placement/region; do
  printf '%s: ' "$field"
  curl -fsS -H "X-aws-ec2-metadata-token: $token" "$imds/meta-data/$field"
  printf '\n'
done
ip=$(curl -fsS -H "X-aws-ec2-metadata-token: $token" "$imds/meta-data/public-ipv4")
domain=wordpress32.${ip//./-}.nip.io
sample=wordpress32.34-206-165-128.nip.io
printf 'IP: %s\nDominio: %s\n' "$ip" "$domain"
lsblk -dn -o NAME,SIZE
~~~

**DNS ·** Compruebo que el dominio devuelve la IP pública de EC2.

~~~bash
dig +short A "$domain"
~~~

**Credenciales ·** En `nano` relleno `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `WORDPRESS_PASSWORD` y `WORDPRESS_EMAIL`. Guardo con `Ctrl+O`, `Enter` y `Ctrl+X`.

~~~bash
test -f .env || cp .env.example .env
chmod 600 .env
sed -i "s/^DOMAIN=.*/DOMAIN=$domain/" .env
nano .env
git check-ignore .env
~~~

**Versiones y configuración ·** Compruebo Docker, Compose, las imágenes y las redes del [archivo de mi entrega](docker-compose.yml).

~~~bash
docker --version
docker compose version
docker compose config --quiet
docker compose config --images
docker compose config --networks
~~~

![Configuración, imágenes y redes de Compose](capturas/02-compose.png)

## 3. Probar WordPress y phpMyAdmin por HTTP

**Primer arranque ·** Inicio MySQL, WordPress y phpMyAdmin. Dejo vacío el nombre de WordPress durante la prueba HTTP.

~~~bash
WORDPRESS_HOSTNAME= WORDPRESS_ENABLE_HTTPS=no docker compose up -d mysql wordpress phpmyadmin
docker compose ps
~~~

**Comprobar desde EC2 ·** Espero a que MySQL figure como `healthy` y a que WordPress termine de instalarse. Después compruebo que los dos servicios devuelven `200`.

~~~bash
curl -fsS -o /dev/null -w 'WordPress HTTP %{http_code}\n' http://127.0.0.1:18082/
curl -fsS -o /dev/null -w 'phpMyAdmin HTTP %{http_code}\n' http://127.0.0.1:8082/
~~~

<details>
<summary>En mi equipo · Abrir WordPress y phpMyAdmin en el navegador</summary>

Abro otra **terminal integrada local de VS Code** con PowerShell y dejo el túnel abierto. En el navegador entro en `http://127.0.0.1:18082/` para WordPress y `http://127.0.0.1:8082/` para phpMyAdmin. Después vuelvo a la terminal Ubuntu de la práctica.

~~~powershell
ssh -N -L 18082:127.0.0.1:18082 -L 8082:127.0.0.1:8082 Docker-Despliegue
~~~

</details>

![WordPress y phpMyAdmin respondiendo por HTTP](capturas/03-acceso-http.png)
![Portada de WordPress desde el túnel SSH](capturas/03a-wordpress-http.png)
![phpMyAdmin desde el túnel SSH](capturas/03b-phpmyadmin.png)

## 4. Preparar Apache y probar HTTPS-PORTAL

**Apache por HTTP ·** Creo el directorio del reto HTTP-01 y activo el [sitio HTTP](apache/). El comando `sed` adapta el dominio del archivo al de mi instancia.

~~~bash
webroot=/var/www/wordpress32-acme
sudo install -d -m 0755 "$webroot/.well-known/acme-challenge"
sudo a2enmod ssl proxy proxy_http
sed "s/${sample//./\\.}/$domain/g" "apache/$sample.conf" \
  | sudo tee "/etc/apache2/sites-available/$domain.conf" >/dev/null
sudo a2ensite "$domain.conf"
sudo apache2ctl configtest && sudo systemctl reload apache2
~~~

**Arrancar en pruebas ·** Inicio HTTPS-PORTAL en modo `staging` y espero a que el registro confirme la emisión.

~~~bash
HTTPS_STAGE=staging docker compose up -d --no-deps https-portal
docker compose exec -T https-portal printenv STAGE
docker compose logs --no-color --tail=50 https-portal
~~~

**Comprobar el certificado de pruebas ·** Consulto el emisor en el puerto local `18444`. Uso `curl -k` en esta comprobación de `staging`.

~~~bash
openssl s_client -connect 127.0.0.1:18444 -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer
curl -k -I --resolve "$domain:18444:127.0.0.1" "https://$domain:18444/"
~~~

![Registro de la emisión en staging consultado desde la terminal](capturas/04-staging.png)

## 5. Activar HTTPS de producción

**Certificado del contenedor ·** Cambio HTTPS-PORTAL a `production`. Espero a que termine la emisión y compruebo el puerto local con la validación TLS activada.

~~~bash
HTTPS_STAGE=production docker compose up -d --no-deps https-portal
docker compose logs --tail=30 https-portal
docker compose exec -T https-portal printenv STAGE
curl -I --resolve "$domain:18444:127.0.0.1" "https://$domain:18444/"
~~~

**Certificado público de Apache ·** Pido a Certbot el certificado del dominio. En una instancia nueva, Certbot me pide un correo de contacto.

~~~bash
sudo certbot certonly --webroot -w "$webroot" --cert-name "$domain" -d "$domain" --keep-until-expiring
~~~

**Actualizar WordPress ·** Vuelvo a levantar el contenedor con HTTPS y uso WP-CLI para cambiar `WP_HOME` y `WP_SITEURL`, que todavía apuntaban a la prueba HTTP. Copio el bloque de WP-CLI completo.

~~~bash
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
~~~

**Apache por HTTPS ·** Activo el sitio del puerto 443, valido la configuración y recargo Apache.

~~~bash
sed "s/${sample//./\\.}/$domain/g" "apache/$sample-ssl.conf" \
  | sudo tee "/etc/apache2/sites-available/$domain-ssl.conf" >/dev/null
sudo a2ensite "$domain-ssl.conf"
sudo apache2ctl configtest && sudo systemctl reload apache2
~~~

![Configuración de Compose, resolución DNS y sitios de Apache en la terminal integrada de VS Code](capturas/dominio-y-apache-32.png)

## 6. Comprobar WordPress y la renovación

**Acceso público ·** Reviso los contenedores, el `301` de HTTP y el `200` de la portada y el inicio de sesión por HTTPS.

~~~bash
docker compose ps
curl -I "http://$domain/"
curl -I "https://$domain/"
curl -I "https://$domain/wp-login.php"
~~~

**Certificados ·** La primera consulta comprueba el certificado del contenedor. La segunda comprueba el certificado público de Apache.

~~~bash
openssl s_client -connect 127.0.0.1:18444 -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -dates
openssl s_client -connect "$domain:443" -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -dates
~~~

**Recarga tras renovar ·** Instalo el script para que Certbot recargue Apache, activo el temporizador y simulo la renovación.

~~~bash
hook=/etc/letsencrypt/renewal-hooks/deploy/reload-wordpress32-apache
sudo install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
sed "s/${sample//./\\.}/$domain/g" apache/recargar-tras-renovar.sh \
  | sudo tee "$hook" >/dev/null
sudo chmod 0755 "$hook"
sudo systemctl enable --now certbot.timer
sudo certbot renew --dry-run --no-random-sleep-on-renew --cert-name "$domain"
~~~

![Comprobaciones de producción](capturas/05-produccion.png)
![WordPress publicado por HTTPS](capturas/06-wordpress-https.png)

<details>
<summary>Comprobar las otras prácticas si están en la misma EC2</summary>

~~~bash
curl -I "https://practica16.${ip//./-}.nip.io/"
curl -I "https://prestashop.${ip//./-}.nip.io/"
~~~

</details>
