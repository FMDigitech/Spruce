#ifndef SPRUCE_CORE_H
#define SPRUCE_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SpruceCancel SpruceCancel;

/// Cancellation token. Create one per job, pass it to spruce_call, and call
/// spruce_cancel_set from any thread to stop that job early.
SpruceCancel *spruce_cancel_new(void);
void spruce_cancel_set(const SpruceCancel *token);
void spruce_cancel_free(SpruceCancel *token);

/// Runs an engine method. `args_json` is a JSON object. Returns `{"ok": ...}` or
/// `{"error": "..."}` as a heap string; release it with spruce_string_free.
char *spruce_call(const char *method, const char *args_json, const SpruceCancel *cancel);

/// Root-helper operations (helper.move, helper.restore, helper.delete, helper.maintenance).
/// Same JSON documents as the XPC protocol. NULL for an unknown method.
char *spruce_helper_call(const char *method, const char *request_json);

void spruce_string_free(char *s);

#ifdef __cplusplus
}
#endif

#endif
