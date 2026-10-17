@include lib.sh

# exam_eventd: the service as the module's last lesson leaves it — the crate, the four modules,
# the filter language and the layers — unless ~/lab/eventd is already there, which it is once the
# first task of the practical has been started
exam_eventd() {
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
  eventd_obs
}
