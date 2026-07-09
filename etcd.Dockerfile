FROM debian:stable

RUN apt update -y
RUN apt install -y etcd-server etcd-client supervisor curl jq nano

COPY supervisord-etcd.conf /etc/supervisor/conf.d/supervisord.conf

CMD ["/usr/bin/supervisord", "-n"]
