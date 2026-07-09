FROM debian:stable

RUN apt update -y
RUN apt install -y postgresql-common
RUN /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
RUN apt install -y postgresql-18 patroni python3-etcd nano sudo supervisor curl jq

COPY patroni.yml /etc/patroni/patroni.yml

RUN mkdir -p /root/.config/patroni /var/lib/postgresql/.config/patroni /var/lib/postgresql/18 \
 && chown postgres:postgres /var/lib/postgresql/18

RUN ln -s /etc/patroni/patroni.yml /root/.config/patroni/patronictl.yaml
RUN ln -s /etc/patroni/patroni.yml /var/lib/postgresql/.config/patroni/patronictl.yaml

COPY supervisord-patroni.conf /etc/supervisor/conf.d/supervisord.conf

CMD ["/usr/bin/supervisord", "-n"]
