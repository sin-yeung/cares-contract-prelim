ARG target_base_image
FROM ${target_base_image}

COPY --from=oss-crs-deps /nix/store /nix/store
COPY --from=oss-crs-deps /usr/local/bin/libCRS /usr/local/bin/libCRS
COPY --from=oss-crs-deps /usr/local/bin/rsync /usr/local/bin/rsync

RUN mkdir -p /opt/contract-verifier
COPY contracts/C-CANCEL-01.json /opt/contract-verifier/C-CANCEL-01.json
COPY probes/probe_cancel_contract.c /opt/contract-verifier/probe_cancel_contract.c
COPY bin/verify_contract.py /opt/contract-verifier/verify_contract.py
COPY bin/run-contract-builder.sh /usr/local/bin/run-contract-builder.sh
RUN chmod +x /usr/local/bin/run-contract-builder.sh

CMD ["/usr/local/bin/run-contract-builder.sh"]
