# Speaker recognition's C inference, shared with the Linux build: one source file, zero
# dependencies beyond libc/libm.
LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)
LOCAL_MODULE := dragonfly-voice
LOCAL_SRC_FILES := voiceprint_jni.c ../../../../../linux/native/voiceprint.c
LOCAL_CFLAGS := -O3 -std=c11
LOCAL_LDLIBS := -lm
include $(BUILD_SHARED_LIBRARY)
