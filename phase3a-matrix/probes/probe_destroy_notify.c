#include <ares.h>
#include <stdio.h>
#include <string.h>

struct destroy_ctx {
    int calls[2];
    int statuses[2];
};

struct item_ctx {
    struct destroy_ctx *parent;
    int idx;
};

static void destroy_cb(void *arg, ares_status_t status, size_t timeouts, const ares_dns_record_t *dnsrec) {
    struct item_ctx *it = (struct item_ctx *)arg;
    (void)timeouts;
    (void)dnsrec;
    it->parent->calls[it->idx]++;
    it->parent->statuses[it->idx] = (int)status;
}

int main(void) {
    ares_channel_t *ch = NULL;
    struct ares_options opts;
    struct destroy_ctx dctx;
    struct item_ctx items[2];
    const char *names[2] = {"d1.example.com", "d2.example.com"};
    int i;

    memset(&opts, 0, sizeof(opts));
    memset(&dctx, 0, sizeof(dctx));
    for (i = 0; i < 2; i++) {
        dctx.statuses[i] = -1;
        items[i].parent = &dctx;
        items[i].idx = i;
    }

    if (ares_library_init(ARES_LIB_INIT_ALL) != ARES_SUCCESS) return 2;
    opts.tries = 1;
    opts.timeout = 5000;
    if (ares_init_options(&ch, &opts, ARES_OPT_TRIES | ARES_OPT_TIMEOUTMS) != ARES_SUCCESS) return 2;
    if (ares_set_servers_ports_csv(ch, "127.0.0.1:53097") != ARES_SUCCESS) return 2;

    for (i = 0; i < 2; i++) {
        if (ares_query_dnsrec(ch, names[i], ARES_CLASS_IN, ARES_REC_TYPE_A, destroy_cb, &items[i], NULL) != ARES_SUCCESS)
            return 2;
    }

    ares_destroy(ch);

    printf("{\"q1_calls\":%d,\"q2_calls\":%d,"
           "\"q1_edestruction\":%d,\"q2_edestruction\":%d}\n",
           dctx.calls[0], dctx.calls[1],
           (dctx.statuses[0] == ARES_EDESTRUCTION ? 1 : 0),
           (dctx.statuses[1] == ARES_EDESTRUCTION ? 1 : 0));

    ares_library_cleanup();
    return 0;
}
