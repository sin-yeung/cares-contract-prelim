#include <ares.h>
#include <stdio.h>
#include <string.h>

struct multi_ctx {
    int calls[3];
    int statuses[3];
};

struct item_ctx {
    struct multi_ctx *parent;
    int idx;
};

static void multi_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct item_ctx *it = (struct item_ctx *)arg;
    (void)timeouts;
    (void)dnsrec;
    it->parent->calls[it->idx]++;
    it->parent->statuses[it->idx] = (int)status;
}

int main(void) {
    ares_channel_t *ch = NULL;
    struct ares_options opts;
    struct multi_ctx mctx;
    struct item_ctx items[3];
    const char *names[3] = {"m1.example.com", "m2.example.com", "m3.example.com"};
    int i;

    memset(&opts, 0, sizeof(opts));
    memset(&mctx, 0, sizeof(mctx));
    for (i = 0; i < 3; i++) {
        mctx.statuses[i] = -1;
        items[i].parent = &mctx;
        items[i].idx = i;
    }

    if (ares_library_init(ARES_LIB_INIT_ALL) != ARES_SUCCESS) return 2;
    opts.tries = 1;
    opts.timeout = 5000;
    if (ares_init_options(&ch, &opts, ARES_OPT_TRIES | ARES_OPT_TIMEOUTMS) != ARES_SUCCESS) return 2;
    if (ares_set_servers_ports_csv(ch, "127.0.0.1:53098") != ARES_SUCCESS) return 2;

    for (i = 0; i < 3; i++) {
        if (ares_query_dnsrec(ch, names[i], ARES_CLASS_IN, ARES_REC_TYPE_A, multi_cb, &items[i], NULL) != ARES_SUCCESS)
            return 2;
    }

    ares_cancel(ch);
    size_t active_after = ares_queue_active_queries(ch);

    printf("{\"q1_calls\":%d,\"q2_calls\":%d,\"q3_calls\":%d,"
           "\"q1_cancelled\":%d,\"q2_cancelled\":%d,\"q3_cancelled\":%d,"
           "\"active_queries_after_cancel\":%zu}\n",
           mctx.calls[0], mctx.calls[1], mctx.calls[2],
           (mctx.statuses[0] == ARES_ECANCELLED ? 1 : 0),
           (mctx.statuses[1] == ARES_ECANCELLED ? 1 : 0),
           (mctx.statuses[2] == ARES_ECANCELLED ? 1 : 0),
           active_after);

    ares_destroy(ch);
    ares_library_cleanup();
    return 0;
}
