ARG target_base_image
FROM ${target_base_image}

COPY --from=oss-crs-deps /nix/store /nix/store
COPY --from=oss-crs-deps /usr/local/bin/libCRS /usr/local/bin/libCRS
COPY --from=oss-crs-deps /usr/local/bin/rsync /usr/local/bin/rsync

COPY bin/run-default-builder.sh /usr/local/bin/run-default-builder.sh
RUN chmod +x /usr/local/bin/run-default-builder.sh

CMD ["/usr/local/bin/run-default-builder.sh"]
