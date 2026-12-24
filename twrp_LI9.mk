# Inherit from those products. Most specific first.
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/base.mk)

# Inherit from TWRP configuration
$(call inherit-product, vendor/twrp/config/common.mk)

# Inherit from LI9 hardware configuration
$(call inherit-product, device/tecno/LI9/device.mk)

PRODUCT_DEVICE := LI9
PRODUCT_NAME := twrp_LI9
PRODUCT_BRAND := TECNO
PRODUCT_MODEL := TECNO LI9
PRODUCT_MANUFACTURER := TECNO
