# 可选：用 Theos 编译（已安装 Theos 时）
TARGET := iphone:clang:latest:12.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = iBoxNoAd
iBoxNoAd_FILES = iBoxNoAd.m
iBoxNoAd_CFLAGS = -fobjc-arc
iBoxNoAd_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/library.mk
