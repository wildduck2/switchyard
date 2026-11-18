# Ubuntu's own Apache configuration moved to the lab port 8180 and started by nlab, as in "Apache httpd on Ubuntu"
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername > /dev/null
nlab start apache /etc/apache2/apache2.conf > /dev/null
