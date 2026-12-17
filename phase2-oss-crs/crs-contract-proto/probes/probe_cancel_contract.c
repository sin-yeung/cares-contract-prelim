#include <ares.h>
#include <stdio.h>
#include <string.h>

struct probe_ctx {
    ares_channel_t *ch;
    int q1_calls;
    int q1_status;
    int q2_submit_rc;
    int q2_calls;
    int q2_status;
};

static void q2_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct probe_ctx *ctx = (struct probe_ctx *)arg;
    (void)timeouts;
    (void)dnsrec;
    ctx->q2_calls++;
    ctx->q2_status = (int)status;
}

static void q1_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct probe_ctx *ctx = (struct probe_ctx *)arg;
    (void)timeouts;
    (void)dnsrec;
    ctx->q1_calls++;
    ctx->q1_status = (int)status;
    if (ctx->q1_calls == 1) {
        ctx->q2_submit_rc = (int)ares_query_dnsrec(
            ctx->ch, "q2.example.com", ARES_CLASS_IN, ARES_REC_TYPE_A, q2_cb, ctx, NULL);
    }
}

int main(void) {
    struct probe_ctx ctx;
    struct ares_options opts;
    memset(&ctx, 0, sizeof(ctx));
    memset(&opts, 0, sizeof(opts));
    ctx.q2_submit_rc = -1;

    if (ares_library_init(ARES_LIB_INIT_ALL) != ARES_SUCCESS) return 2;
    opts.tries = 1;
    opts.timeout = 5000;
    if (ares_init_options(&ctx.ch, &opts, ARES_OPT_TRIES | ARES_OPT_TIMEOUTMS) != ARES_SUCCESS) return 2;
    if (ares_set_servers_ports_csv(ctx.ch, "127.0.0.1:53099") != ARES_SUCCESS) return 2;

    if (ares_query_dnsrec(ctx.ch, "q1.example.com", ARES_CLASS_IN, ARES_REC_TYPE_A, q1_cb, &ctx, NULL) != ARES_SUCCESS)
        return 2;

    ares_cancel(ctx.ch);
    int q2_during_first = ctx.q2_calls;
    size_t active_after_first = ares_queue_active_queries(ctx.ch);

    ares_cancel(ctx.ch);
    size_t active_final = ares_queue_active_queries(ctx.ch);

    printf("{\"q1_cancel_calls\":%d,\"q1_cancelled\":%d,\"q2_submit_status\":%d,"
           "\"q2_calls_during_first_cancel\":%d,\"active_queries_after_first_cancel\":%zu,"
           "\"q2_calls_after_second_cancel\":%d,\"active_queries_final\":%zu}\n",
           ctx.q1_calls, (ctx.q1_status == ARES_ECANCELLED ? 1 : 0), ctx.q2_submit_rc,
           q2_during_first, active_after_first, ctx.q2_calls, active_final);

    ares_destroy(ctx.ch);
    ares_library_cleanup();
    return 0;
}
