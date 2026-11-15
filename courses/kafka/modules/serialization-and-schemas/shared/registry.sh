mkdir -p /home/learner/lab/schemas
# a registry with no schemas: Apicurio keeps them in memory, so a restart empties it.
# klab stop also stops anything else klab started and leaves the default node running.
fresh_registry() {
  klab stop >/dev/null 2>&1
  klab registry >/dev/null
}
# register SUBJECT FILE [TYPE]: register a schema file under a subject, print its id
register() {
  jq -n --rawfile s "$2" --arg t "${3:-AVRO}" '{schemaType: $t, schema: $s}' |
    curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- \
      "http://localhost:8081/apis/ccompat/v7/subjects/$1/versions" | jq -r .id
}
# set_level SUBJECT LEVEL: the subject's compatibility level ("" for the global one)
set_level() {
  curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' \
    --data "{\"compatibility\": \"$2\"}" "http://localhost:8081/apis/ccompat/v7/config${1:+/$1}" >/dev/null
}
