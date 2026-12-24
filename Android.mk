LOCAL_PATH := $(call my-dir)

ifeq ($(TARGET_DEVICE),LI9)
include $(call all-subdir-makefiles,$(LOCAL_PATH))
endif
