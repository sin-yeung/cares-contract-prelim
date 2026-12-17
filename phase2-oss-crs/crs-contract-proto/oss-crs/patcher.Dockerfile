FROM local/crs-contract-proto-base:0.1.0

COPY --from=oss-crs-deps /nix/store /nix/store
COPY --from=oss-crs-deps /usr/local/bin/libCRS /usr/local/bin/libCRS
COPY --from=oss-crs-deps /usr/local/bin/rsync /usr/local/bin/rsync

RUN mkdir -p /opt/proto/patches
COPY patches/M_overeager_cancel_drain.diff /opt/proto/patches/M_overeager_cancel_drain.diff
COPY patches/R_upstream_src_fix.diff /opt/proto/patches/R_upstream_src_fix.diff
COPY bin/run-patcher.sh /usr/local/bin/run-patcher.sh
RUN chmod +x /usr/local/bin/run-patcher.sh

CMD ["/usr/local/bin/run-patcher.sh"]
