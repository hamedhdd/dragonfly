// Thin JNI bridge to linux/native/voiceprint.c. Loaded on demand by NativeVoiceprints; if the
// library or weights are absent the app still runs and listens normally.
#include <jni.h>
#include <stdint.h>

extern void *cvp_load(const char *path);
extern int cvp_embed_s16(void *model, const int16_t *samples, int n, float *out, int threads);

JNIEXPORT jlong JNICALL Java_ir_silversky_dragonfly_NativeVoiceprints_nativeLoad(
    JNIEnv *env, jobject thiz, jstring path) {
    (void)thiz;
    if (!path) return 0;
    const char *p = (*env)->GetStringUTFChars(env, path, NULL);
    if (!p) return 0;
    void *m = cvp_load(p);
    (*env)->ReleaseStringUTFChars(env, path, p);
    return (jlong)(uintptr_t)m;
}

JNIEXPORT jint JNICALL Java_ir_silversky_dragonfly_NativeVoiceprints_nativeEmbed(
    JNIEnv *env, jobject thiz, jlong model, jshortArray samples, jint n, jfloatArray out) {
    (void)thiz;
    void *m = (void *)(uintptr_t)model;
    if (!m || !samples || !out || n <= 0) return -1;
    jshort *s = (*env)->GetShortArrayElements(env, samples, NULL);
    if (!s) return -1;
    jfloat *o = (*env)->GetFloatArrayElements(env, out, NULL);
    if (!o) {
        (*env)->ReleaseShortArrayElements(env, samples, s, JNI_ABORT);
        return -1;
    }
    int r = cvp_embed_s16(m, (const int16_t *)s, (int)n, (float *)o, 0);
    (*env)->ReleaseShortArrayElements(env, samples, s, JNI_ABORT);
    (*env)->ReleaseFloatArrayElements(env, out, o, 0);
    return (jint)r;
}
