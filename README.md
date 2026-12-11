# Práctica 3.2 · WordPress con Docker Compose

Monté WordPress y phpMyAdmin con Docker Compose. Probé los dos por HTTP y luego publiqué WordPress por HTTPS en la misma EC2 que usé en las otras prácticas. [Enunciado de la práctica](https://josejuansanchez.org/iaw/practica-wordpress-docker/index.html)

## 1. Preparar la instancia y Compose

En el grupo de seguridad de AWS dejé SSH (22) accesible desde mi IP y HTTP (80) y HTTPS (443) para el sitio. Para entrar desde mi equipo cambié la ruta de la clave y la IP por las de mi instancia.

~~~bash
ssh -i ~/.ssh/CLAVE.pem ubuntu@IP_PUBLICA
~~~

Reutilicé Docker y Docker Compose. En otra instancia Ubuntu puedo instalarlos con el mismo script y volver a entrar por SSH para aplicar el grupo `docker`.

~~~bash
wget -O ~/install_docker.sh https://gist.githubusercontent.com/josejuansanchez/0c7f9f6e9b8ac8b3681ec75aadacbee4/raw/5f7c2b3abd51eea3b9b7270a9309843ba3db1f9e/install_docker.sh
chmod +x ~/install_docker.sh
sudo ~/install_docker.sh
~~~

~~~bash
sudo apt update
sudo apt install -y git curl dnsutils apache2 certbot ca-certificates openssl
git clone https://github.com/Nasvil-exp/Practica3.2.git
cd Practica3.2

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
docker --version
docker compose version
dig +short A "$domain"
~~~

En `.env` rellené `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `WORDPRESS_PASSWORD` y `WORDPRESS_EMAIL`. El [Compose de mi entrega](docker-compose.yml) levanta WordPress de Bitnami, MySQL, phpMyAdmin y HTTPS-PORTAL.

~~~bash
cp -n .env.example .env
chmod 600 .env
sed -i "s/^DOMAIN=.*/DOMAIN=$domain/" .env
nano .env
git check-ignore .env
docker compose config --quiet
docker compose config --images
docker compose config --networks
~~~

## 2. Probar WordPress y phpMyAdmin por HTTP

Dejé vacío el nombre de WordPress durante el primer arranque para poder abrirlo por HTTP. Esperé a que MySQL estuviera `healthy` y a que WordPress acabara de instalarse.

~~~bash
WORDPRESS_HOSTNAME= WORDPRESS_ENABLE_HTTPS=no docker compose up -d mysql wordpress phpmyadmin
docker compose ps
curl -fsS -o /dev/null -w 'WordPress HTTP %{http_code}\n' http://127.0.0.1:18082/
curl -fsS -o /dev/null -w 'phpMyAdmin HTTP %{http_code}\n' http://127.0.0.1:8082/
~~~

Para abrir `http://127.0.0.1:18082/` y `http://127.0.0.1:8082/` en el navegador de mi equipo, dejé el túnel SSH abierto en otra terminal.

~~~bash
ssh -i ~/.ssh/CLAVE.pem -N \
  -L 18082:127.0.0.1:18082 -L 8082:127.0.0.1:8082 ubuntu@IP_PUBLICA
~~~

![WordPress y phpMyAdmin respondiendo por HTTP](capturas/03-acceso-http.png)

## 3. Emitir el certificado de pruebas

Configuré el [host virtual de Apache](apache/) para que Let’s Encrypt pudiera leer los retos HTTP-01 desde Internet. Apache usa 80 y 443, mientras que HTTPS-PORTAL usa 18083 y 18444 en local. Los comandos adaptan el dominio de los archivos Apache a la IP de la instancia.

~~~bash
webroot=/var/www/wordpress32-acme
sudo install -d -m 0755 "$webroot/.well-known/acme-challenge"
sudo a2enmod ssl proxy proxy_http
sed "s/${sample//./\\.}/$domain/g" "apache/$sample.conf" \
  | sudo tee "/etc/apache2/sites-available/$domain.conf" >/dev/null
sudo a2ensite "$domain.conf"
sudo apache2ctl configtest && sudo systemctl reload apache2

HTTPS_STAGE=staging docker compose up -d --no-deps https-portal
docker compose exec -T https-portal printenv STAGE
docker compose logs --no-color --tail=50 https-portal
openssl s_client -connect 127.0.0.1:18444 -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer
curl -k -I --resolve "$domain:18444:127.0.0.1" "https://$domain:18444/"
~~~

Esperé a ver el emisor `STAGING`. Usé `-k` para esa prueba local.

## 4. Pasar a producción

Pedí el certificado del contenedor en modo producción y el certificado público de Apache con Certbot. En una instancia nueva, Certbot pide un correo de contacto.

~~~bash
HTTPS_STAGE=production docker compose up -d --no-deps https-portal
docker compose logs --tail=30 https-portal
docker compose exec -T https-portal printenv STAGE
curl -I --resolve "$domain:18444:127.0.0.1" "https://$domain:18444/"
sudo certbot certonly --webroot -w "$webroot" --cert-name "$domain" -d "$domain" --keep-until-expiring
~~~

Como WordPress ya guardaba la configuración de la prueba HTTP en su volumen, reinicié el servicio con HTTPS y actualicé las dos URL en `wp-config.php` con WP-CLI.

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

Activé el host virtual HTTPS e instalé el script que recarga Apache cuando Certbot renueva el certificado público.

~~~bash
sed "s/${sample//./\\.}/$domain/g" "apache/$sample-ssl.conf" \
  | sudo tee "/etc/apache2/sites-available/$domain-ssl.conf" >/dev/null
sudo a2ensite "$domain-ssl.conf"
sudo apache2ctl configtest && sudo systemctl reload apache2

hook=/etc/letsencrypt/renewal-hooks/deploy/reload-wordpress32-apache
sudo install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
sed "s/${sample//./\\.}/$domain/g" apache/recargar-tras-renovar.sh \
  | sudo tee "$hook" >/dev/null
sudo chmod 0755 "$hook"
sudo systemctl enable --now certbot.timer
~~~

## 5. Comprobar el sitio

~~~bash
docker compose ps
curl -I "http://$domain/"
curl -I "https://$domain/"
curl -I "https://$domain/wp-login.php"
openssl s_client -connect 127.0.0.1:18444 -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -dates
openssl s_client -connect "$domain:443" -servername "$domain" </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -dates
sudo certbot renew --dry-run --no-random-sleep-on-renew --cert-name "$domain"
~~~

Vi un `301` por HTTP y un `200` por HTTPS. Abrí también `/wp-admin/` para comprobar el acceso al panel. Como compartía la instancia, comprobé las otras dos webs con los mismos dominios.

~~~bash
curl -I "https://practica16.${ip//./-}.nip.io/"
curl -I "https://prestashop.${ip//./-}.nip.io/"
~~~

![Comprobaciones de producción](capturas/05-produccion.png)
![WordPress publicado por HTTPS](capturas/06-wordpress-https.png)
