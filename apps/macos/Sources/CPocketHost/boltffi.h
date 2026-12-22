#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#if defined(_MSC_VER)
#include <intrin.h>
#elif !defined(__cplusplus)
#include <stdatomic.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t code;
} FfiStatus;

#ifdef __cplusplus
static inline FfiStatus boltffi_status_from_code(int32_t code) {
    FfiStatus status = { code };
    return status;
}
#define FFI_STATUS_OK boltffi_status_from_code(0)
#define FFI_STATUS_NULL_POINTER boltffi_status_from_code(1)
#define FFI_STATUS_BUFFER_TOO_SMALL boltffi_status_from_code(2)
#define FFI_STATUS_INVALID_ARG boltffi_status_from_code(3)
#define FFI_STATUS_CANCELLED boltffi_status_from_code(4)
#define FFI_STATUS_INTERNAL_ERROR boltffi_status_from_code(100)
#else
#define FFI_STATUS_OK ((FfiStatus){0})
#define FFI_STATUS_NULL_POINTER ((FfiStatus){1})
#define FFI_STATUS_BUFFER_TOO_SMALL ((FfiStatus){2})
#define FFI_STATUS_INVALID_ARG ((FfiStatus){3})
#define FFI_STATUS_CANCELLED ((FfiStatus){4})
#define FFI_STATUS_INTERNAL_ERROR ((FfiStatus){100})
#endif

typedef struct {
    uint8_t *ptr;
    uintptr_t len;
    uintptr_t cap;
    uintptr_t align;
} FfiBuf_u8;

typedef struct {
    uint8_t *ptr;
    uintptr_t len;
    uintptr_t cap;
} FfiString;

typedef struct {
    FfiString message;
} FfiError;

typedef struct {
    const uint8_t *ptr;
    uintptr_t len;
} FfiSpan;

typedef const void *RustFutureHandle;
typedef int8_t StreamPollResult;
typedef int32_t WaitResult;
typedef void (*RustFutureContinuationCallback)(uint64_t callback_data, int8_t poll_result);
typedef void (*StreamContinuationCallback)(uint64_t callback_data, StreamPollResult result);

#if defined(_MSC_VER)
static inline bool boltffi_atomic_u8_cas(uint8_t *state, uint8_t expected, uint8_t desired) {
    return _InterlockedCompareExchange8((volatile char *)state, (char)desired, (char)expected) == (char)expected;
}

static inline uint64_t boltffi_atomic_u64_exchange(uint64_t *slot, uint64_t value) {
    return (uint64_t)_InterlockedExchange64((volatile __int64 *)slot, (__int64)value);
}

static inline bool boltffi_atomic_u64_cas(uint64_t *slot, uint64_t expected, uint64_t desired) {
    return (uint64_t)_InterlockedCompareExchange64((volatile __int64 *)slot, (__int64)desired, (__int64)expected) == expected;
}

static inline uint64_t boltffi_atomic_u64_load(uint64_t *slot) {
    return (uint64_t)_InterlockedCompareExchange64((volatile __int64 *)slot, 0, 0);
}
#elif defined(__cplusplus) && (defined(__clang__) || defined(__GNUC__))
static inline bool boltffi_atomic_u8_cas(uint8_t *state, uint8_t expected, uint8_t desired) {
    return __atomic_compare_exchange_n(state, &expected, desired, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}

static inline uint64_t boltffi_atomic_u64_exchange(uint64_t *slot, uint64_t value) {
    return __atomic_exchange_n(slot, value, __ATOMIC_ACQ_REL);
}

static inline bool boltffi_atomic_u64_cas(uint64_t *slot, uint64_t expected, uint64_t desired) {
    return __atomic_compare_exchange_n(slot, &expected, desired, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}

static inline uint64_t boltffi_atomic_u64_load(uint64_t *slot) {
    return __atomic_load_n(slot, __ATOMIC_ACQUIRE);
}
#elif defined(__cplusplus)
#error "BoltFFI C++ atomics require GCC, Clang, or MSVC"
#else
static inline bool boltffi_atomic_u8_cas(uint8_t *state, uint8_t expected, uint8_t desired) {
    return atomic_compare_exchange_strong_explicit((_Atomic uint8_t *)state, &expected, desired, memory_order_acq_rel, memory_order_acquire);
}

static inline uint64_t boltffi_atomic_u64_exchange(uint64_t *slot, uint64_t value) {
    return atomic_exchange_explicit((_Atomic uint64_t *)slot, value, memory_order_acq_rel);
}

static inline bool boltffi_atomic_u64_cas(uint64_t *slot, uint64_t expected, uint64_t desired) {
    return atomic_compare_exchange_strong_explicit((_Atomic uint64_t *)slot, &expected, desired, memory_order_acq_rel, memory_order_acquire);
}

static inline uint64_t boltffi_atomic_u64_load(uint64_t *slot) {
    return atomic_load_explicit((_Atomic uint64_t *)slot, memory_order_acquire);
}
#endif

typedef struct {
    uint64_t handle;
    const void *vtable;
} BoltFFICallbackHandle;

void boltffi_free_string(FfiString string);
void boltffi_free_buf(FfiBuf_u8 buf);
FfiString boltffi_buf_into_string(FfiBuf_u8 buf);
FfiBuf_u8 boltffi_buf_from_bytes(const uint8_t *ptr, uintptr_t len);
FfiBuf_u8 boltffi_buf_with_len(uintptr_t len);
FfiBuf_u8 boltffi_callback_error(const uint8_t *message, uintptr_t length);
FfiStatus boltffi_last_error_message(FfiString *out);
void boltffi_clear_last_error(void);
typedef int32_t ___AckCode;
#define ACK_CODE_DENIED ((___AckCode)0)
#define ACK_CODE_EXPIRED ((___AckCode)1)
#define ACK_CODE_UNKNOWN ((___AckCode)2)
#define ACK_CODE_BAD_ARGS ((___AckCode)3)
#define ACK_CODE_FAILED ((___AckCode)4)
#define ACK_CODE_CONFLICT ((___AckCode)5)
typedef int32_t ___AdoErrorKind;
#define ADO_ERROR_KIND_NOT_CONFIGURED ((___AdoErrorKind)0)
#define ADO_ERROR_KIND_UNAUTHORIZED ((___AdoErrorKind)1)
#define ADO_ERROR_KIND_NETWORK ((___AdoErrorKind)2)
#define ADO_ERROR_KIND_HTTP ((___AdoErrorKind)3)
#define ADO_ERROR_KIND_MISSING ((___AdoErrorKind)4)
#define ADO_ERROR_KIND_REMOVED ((___AdoErrorKind)5)
#define ADO_ERROR_KIND_CHANGED ((___AdoErrorKind)6)
typedef int32_t ___HostErrorKind;
#define HOST_ERROR_KIND_SAVE_FAILED ((___HostErrorKind)0)
#define HOST_ERROR_KIND_USB_FAILED ((___HostErrorKind)1)
#define HOST_ERROR_KIND_LAN_FAILED ((___HostErrorKind)2)
#define HOST_ERROR_KIND_INVITE_EXPIRED ((___HostErrorKind)3)
#define HOST_ERROR_KIND_PAIR_REJECTED ((___HostErrorKind)4)
#define HOST_ERROR_KIND_PAIR_FAILED ((___HostErrorKind)5)
#define HOST_ERROR_KIND_PAIR_RETRYING ((___HostErrorKind)6)
#define HOST_ERROR_KIND_SESSION_ENDED ((___HostErrorKind)7)
#define HOST_ERROR_KIND_AGENT_FAILED ((___HostErrorKind)8)
#define HOST_ERROR_KIND_PANEL_FAILED ((___HostErrorKind)9)
typedef uint32_t ___HostEvent;
#define HOST_EVENT_PAIRED ((___HostEvent)0)
#define HOST_EVENT_PAIR_REQUESTED ((___HostEvent)1)
#define HOST_EVENT_APPROVAL_REQUESTED ((___HostEvent)2)
#define HOST_EVENT_CONNECTED ((___HostEvent)3)
#define HOST_EVENT_DISCONNECTED ((___HostEvent)4)
#define HOST_EVENT_ERROR ((___HostEvent)5)
#define HOST_EVENT_STATE_CHANGED ((___HostEvent)6)
#define HOST_EVENT_NEW_KEY ((___HostEvent)7)
#define HOST_EVENT_SOUND_COMMAND ((___HostEvent)8)
#define HOST_EVENT_APP_REQUESTED ((___HostEvent)9)
typedef uint32_t ___HostFfiError;
#define HOST_FFI_ERROR_ACK ((___HostFfiError)0)
#define HOST_FFI_ERROR_ADO ((___HostFfiError)1)
#define HOST_FFI_ERROR_JIRA ((___HostFfiError)2)
#define HOST_FFI_ERROR_IO ((___HostFfiError)3)
#define HOST_FFI_ERROR_BAD_INPUT ((___HostFfiError)4)
typedef uint32_t ___IcloudStatus;
#define ICLOUD_STATUS_OFF ((___IcloudStatus)0)
#define ICLOUD_STATUS_UNAVAILABLE ((___IcloudStatus)1)
#define ICLOUD_STATUS_SYNCED ((___IcloudStatus)2)
#define ICLOUD_STATUS_WAITING ((___IcloudStatus)3)
#define ICLOUD_STATUS_CONFLICT ((___IcloudStatus)4)
#define ICLOUD_STATUS_NEEDS_UPDATE ((___IcloudStatus)5)
#define ICLOUD_STATUS_FAILED ((___IcloudStatus)6)
typedef int32_t ___JiraAction;
#define JIRA_ACTION_CREATE ((___JiraAction)0)
#define JIRA_ACTION_UPDATE ((___JiraAction)1)
#define JIRA_ACTION_HELD ((___JiraAction)2)
typedef int32_t ___JiraErrorKind;
#define JIRA_ERROR_KIND_NOT_CONFIGURED ((___JiraErrorKind)0)
#define JIRA_ERROR_KIND_UNAUTHORIZED ((___JiraErrorKind)1)
#define JIRA_ERROR_KIND_NETWORK ((___JiraErrorKind)2)
#define JIRA_ERROR_KIND_HTTP ((___JiraErrorKind)3)
#define JIRA_ERROR_KIND_ADO_NOT_CONFIGURED ((___JiraErrorKind)4)
#define JIRA_ERROR_KIND_ADO_UNAUTHORIZED ((___JiraErrorKind)5)
#define JIRA_ERROR_KIND_ADO_NETWORK ((___JiraErrorKind)6)
#define JIRA_ERROR_KIND_ADO_HTTP ((___JiraErrorKind)7)
#define JIRA_ERROR_KIND_AREA_MISSING ((___JiraErrorKind)8)
#define JIRA_ERROR_KIND_ITERATION_MISSING ((___JiraErrorKind)9)
#define JIRA_ERROR_KIND_MISSING ((___JiraErrorKind)10)
#define JIRA_ERROR_KIND_CHANGED ((___JiraErrorKind)11)
#define JIRA_ERROR_KIND_DENIED ((___JiraErrorKind)12)
#define JIRA_ERROR_KIND_BUSY ((___JiraErrorKind)13)
typedef int32_t ___JiraOutcome;
#define JIRA_OUTCOME_CREATED ((___JiraOutcome)0)
#define JIRA_OUTCOME_UPDATED ((___JiraOutcome)1)
#define JIRA_OUTCOME_SKIPPED ((___JiraOutcome)2)
#define JIRA_OUTCOME_FAILED ((___JiraOutcome)3)
typedef int32_t ___JiraPhase;
#define JIRA_PHASE_CONNECTING ((___JiraPhase)0)
#define JIRA_PHASE_COMPARING ((___JiraPhase)1)
#define JIRA_PHASE_WRITING ((___JiraPhase)2)
typedef int32_t ___JiraRunKind;
#define JIRA_RUN_KIND_SYNC ((___JiraRunKind)0)
#define JIRA_RUN_KIND_DRY_RUN ((___JiraRunKind)1)
#define JIRA_RUN_KIND_RETRY ((___JiraRunKind)2)
typedef struct {
    void (*free)(uint64_t);
    uint64_t (*clone)(uint64_t);
    void (*on_event)(uint64_t, const uint8_t *, uintptr_t);
} ___HostListenerVTable;
void boltffi_register_callback_19pocketdesk_host_ffi12HostListener(const ___HostListenerVTable *vtable);
BoltFFICallbackHandle boltffi_create_callback_19pocketdesk_host_ffi12HostListener(uint64_t handle);
void boltffi_release_class_19pocketdesk_host_ffi10PocketHost(uint64_t handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync_complete(RustFutureHandle handle, FfiStatus *out_status, uint32_t *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_sync_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11ado_pending_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost8ado_push(uint64_t receiver, const uint8_t *rows_ptr, uintptr_t rows_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_push_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_push_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_push_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_push_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8ado_push_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview_complete(RustFutureHandle handle, FfiStatus *out_status, FfiBuf_u8 *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_preview_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost10jira_check(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_check_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_check_complete(RustFutureHandle handle, FfiStatus *out_status, FfiBuf_u8 *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_check_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_check_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_check_free(RustFutureHandle handle);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost13jira_progress(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost21jira_preview_progress(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_dry_run_free(RustFutureHandle handle);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost11jira_cancel(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply(uint64_t receiver, const uint8_t *keys_ptr, uintptr_t keys_len, bool dry_run);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10jira_apply_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed(uint64_t receiver, uint64_t run_id);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_retry_failed_free(RustFutureHandle handle);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost9jira_runs(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog(uint64_t receiver, bool refresh);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog_complete(RustFutureHandle handle, FfiStatus *out_status, FfiBuf_u8 *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12jira_catalog_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history(uint64_t receiver, uint64_t id);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history_complete(RustFutureHandle handle, FfiStatus *out_status, FfiBuf_u8 *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost17jira_item_history_free(RustFutureHandle handle);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost10jira_rules(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost18jira_default_rules(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost14set_jira_rules(uint64_t receiver, const uint8_t *rules_ptr, uintptr_t rules_len);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost7host_id(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost13create_invite(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost7devices(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost13forget_device(uint64_t receiver, const uint8_t *fp_ptr, uintptr_t fp_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13forget_device_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13forget_device_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13forget_device_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13forget_device_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13forget_device_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost7new_key(uint64_t receiver);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost7new_key_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost7new_key_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost7new_key_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost7new_key_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost7new_key_free(RustFutureHandle handle);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost7resolve(uint64_t receiver, uint64_t id, bool answer);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost10answer_app(uint64_t receiver, uint64_t id, const uint8_t *reply_json_ptr, uintptr_t reply_json_len);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost8snapshot(uint64_t receiver, const uint8_t *module_ptr, uintptr_t module_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8snapshot_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8snapshot_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8snapshot_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8snapshot_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost8snapshot_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats(uint64_t receiver, int64_t tz_ms);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost11focus_stats_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost9add_panel(uint64_t receiver, const uint8_t *name_ptr, uintptr_t name_len, const uint8_t *serial_ptr, uintptr_t serial_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost9add_panel_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost9add_panel_complete(RustFutureHandle handle, FfiStatus *out_status, FfiBuf_u8 *return_out);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost9add_panel_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost9add_panel_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost9add_panel_free(RustFutureHandle handle);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost6panels(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel(uint64_t receiver, const uint8_t *id_ptr, uintptr_t id_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost12forget_panel_free(RustFutureHandle handle);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost5audit(uint64_t receiver, uint32_t limit);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost10ado_config(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost14set_ado_config(uint64_t receiver, const uint8_t *config_ptr, uintptr_t config_len, const uint8_t *pat_ptr, uintptr_t pat_len);
bool boltffi_method_class_19pocketdesk_host_ffi10PocketHost14icloud_enabled(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost13icloud_status(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud(uint64_t receiver, bool on);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost10set_icloud_free(RustFutureHandle handle);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud(uint64_t receiver, bool keep_mine);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost14resolve_icloud_free(RustFutureHandle handle);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost16clear_ado_config(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost11jira_config(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost15set_jira_config(uint64_t receiver, const uint8_t *config_ptr, uintptr_t config_len, const uint8_t *token_ptr, uintptr_t token_len);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost17clear_jira_config(uint64_t receiver);
FfiBuf_u8 boltffi_method_class_19pocketdesk_host_ffi10PocketHost11agent_token(uint64_t receiver);
FfiStatus boltffi_method_class_19pocketdesk_host_ffi10PocketHost15set_agent_lease(uint64_t receiver, uint32_t minutes);
int64_t boltffi_method_class_19pocketdesk_host_ffi10PocketHost17agent_lease_until(uint64_t receiver);
RustFutureHandle boltffi_method_class_19pocketdesk_host_ffi10PocketHost13local_command(uint64_t receiver, const uint8_t *module_ptr, uintptr_t module_len, const uint8_t *action_ptr, uintptr_t action_len, const uint8_t *args_json_ptr, uintptr_t args_json_len);
int8_t boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13local_command_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13local_command_complete(RustFutureHandle handle, FfiStatus *out_status);
FfiBuf_u8 boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13local_command_panic_message(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13local_command_cancel(RustFutureHandle handle);
void boltffi_async_method_class_19pocketdesk_host_ffi10PocketHost13local_command_free(RustFutureHandle handle);
RustFutureHandle boltffi_function_19pocketdesk_host_ffi10start_host(const uint8_t *settings_ptr, uintptr_t settings_len, BoltFFICallbackHandle listener);
int8_t boltffi_async_function_19pocketdesk_host_ffi10start_host_poll(RustFutureHandle handle, uint64_t callback_data, void (*callback)(uint64_t, int8_t));
FfiBuf_u8 boltffi_async_function_19pocketdesk_host_ffi10start_host_complete(RustFutureHandle handle, FfiStatus *out_status, uint64_t *return_out);
FfiBuf_u8 boltffi_async_function_19pocketdesk_host_ffi10start_host_panic_message(RustFutureHandle handle);
void boltffi_async_function_19pocketdesk_host_ffi10start_host_cancel(RustFutureHandle handle);
void boltffi_async_function_19pocketdesk_host_ffi10start_host_free(RustFutureHandle handle);

#ifdef __cplusplus
}
#endif