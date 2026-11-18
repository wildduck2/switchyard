# The front door's site: an index page over 512 bytes, so both servers compress it, and a stylesheet
mkdir -p /home/learner/lab/site
cat > /home/learner/lab/site/index.html <<'EOF'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>The front door</title>
<link rel="stylesheet" href="/app.css">
</head>
<body>
<h1>The front door</h1>
<p>This page comes from /home/learner/lab/site, whichever server you asked: nginx on port 443 or Caddy on port 8380.</p>
<p>It is longer than 512 bytes on purpose. Caddy's encode leaves smaller responses alone, while nginx's gzip compresses anything from gzip_min_length, 20 bytes, up.</p>
<p>The API lives under /api/ and is answered by app1 and app2 in turn, as long as both are healthy.</p>
</body>
</html>
EOF
printf 'body { font-family: sans-serif; margin: 2em; }\nh1 { color: #234; }\n' > /home/learner/lab/site/app.css
