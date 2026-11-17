# runconfig DIR: read DIR/config the way nginx's configure does for --add-dynamic-module DIR, with a
# stand-in auto/module that prints what the config file declared, one variable per line
runconfig() {
  t=$(mktemp -d)
  mkdir "$t/auto"
  cat > "$t/auto/module" <<'EOF'
echo "type=$ngx_module_type"
echo "name=$ngx_module_name"
echo "incs=$(echo $ngx_module_incs)"
echo "deps=$(echo $ngx_module_deps)"
echo "srcs=$(echo $ngx_module_srcs)"
echo "libs=$(echo $ngx_module_libs)"
echo "link=$ngx_module_link"
EOF
  (
    cd "$t" || exit 1
    ngx_addon_dir=$1
    ngx_module_type= ngx_module_name= ngx_module_incs= ngx_module_deps= ngx_module_srcs= ngx_module_libs=
    ngx_module_link=DYNAMIC
    if [ -f "$1/config" ]; then
      . "$1/config"
      echo "addon=$ngx_addon_name"
    else
      echo "no config file in $1"
    fi
  ) 2>&1
  rm -rf "$t"
}
