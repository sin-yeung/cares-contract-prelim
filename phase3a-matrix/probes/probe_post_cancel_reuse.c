#include <ares.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <string.h>
#include <sys/select.h>

struct reuse_ctx {
    int q1_calls;
    int q1_status;
    int q2_calls;
    int q2_status;
    int q2_got_ip;
};

static void q1_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct reuse_ctx *ctx = (struct reuse_ctx *)arg;
    (void)timeouts;
    (void)dnsrec;
    ctx->q1_calls++;
    ctx->q1_status = (int)status;
}

static void q2_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct reuse_ctx *ctx = (struct reuse_ctx *)arg;
    (void)timeouts;
    ctx->q2_calls++;
    ctx->q2_status = (int)status;
    if (status == ARES_SUCCESS && dnsrec != NULL) {
        size_t cnt = ares_dns_record_rr_cnt(dnsrec, ARES_SECTION_ANSWER);
        for (size_t i = 0; i < cnt; i++) {
            const ares_dns_rr_t *rr = ares_dns_record_rr_get_const(dnsrec, ARES_SECTION_ANSWER, i);
            if (rr != NULL && ares_dns_rr_get_type(rr) == ARES_REC_TYPE_A) {
                const struct in_addr *addr = ares_dns_rr_get_addr(rr, ARES_RR_A_ADDR);
                if (addr != NULL) {
                    char ip[64];
                    if (ares_inet_ntop(AF_INET, addr, ip, sizeof(ip)) != NULL && strcmp(ip, "1.2.3.4") == 0) {
                        ctx->q2_got_ip = 1;
                    }
                }
            }
        }
    }
}

int main(void) {
    ares_channel_t *ch = NULL;
    struct ares_options opts;
    struct reuse_ctx ctx;
    memset(&opts, 0, sizeof(opts));
    memset(&ctx, 0, sizeof(ctx));
    ctx.q1_status = -1;
    ctx.q2_status = -1;

    if (ares_library_init(ARES_LIB_INIT_ALL) != ARES_SUCCESS) return 2;
    opts.tries = 1;
    opts.timeout = 2000;
    if (ares_init_options(&ch, &opts, ARES_OPT_TRIES | ARES_OPT_TIMEOUTMS) != ARES_SUCCESS) return 2;
    if (ares_set_servers_ports_csv(ch, "127.0.0.1:53096") != ARES_SUCCESS) return 2;

    if (ares_query_dnsrec(ch, "q1-drop.example.com", ARES_CLASS_IN, ARES_REC_TYPE_A, q1_cb, &ctx, NULL) != ARES_SUCCESS)
        return 2;

    ares_cancel(ch);
    size_t active_after_cancel = ares_queue_active_queries(ch);

    int q2_submit_rc = (int)ares_query_dnsrec(
        ch, "q2-live.example.com", ARES_CLASS_IN, ARES_REC_TYPE_A, q2_cb, &ctx, NULL);

    if (q2_submit_rc == ARES_SUCCESS) {
        int iter = 0;
        while (ctx.q2_calls == 0 && iter < 40) {
            fd_set read_fds, write_fds;
            struct timeval tv, *tvp;
            FD_ZERO(&read_fds);
            FD_ZERO(&write_fds);
            int nfds = ares_fds(ch, &read_fds, &write_fds);
            if (nfds == 0) break;
            tv.tv_sec = 0;
            tv.tv_usec = 100000;
            tvp = ares_timeout(ch, &tv, &tv);
            select(nfds, &read_fds, &write_fds, NULL, tvp);
            ares_process(ch, &read_fds, &write_fds);
            iter++;
        }
    }

    int reinit_rc = ares_reinit(ch);

    printf("{\"q1_calls\":%d,\"q1_cancelled\":%d,\"active_after_cancel\":%zu,"
           "\"q2_submit_status\":%d,\"q2_calls\":%d,\"q2_success\":%d,"
           "\"q2_got_expected_ip\":%d,\"reinit_status\":%d}\n",
           ctx.q1_calls, (ctx.q1_status == ARES_ECANCELLED ? 1 : 0), active_after_cancel,
           q2_submit_rc, ctx.q2_calls, (ctx.q2_status == ARES_SUCCESS ? 1 : 0),
           ctx.q2_got_ip, reinit_rc);

    ares_destroy(ch);
    ares_library_cleanup();
    return 0;
}
