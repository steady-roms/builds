# Our additions to the product. The build takes this folder as vendor/extra.
# eSIM manager as a system app, and the radio values that the phone's own firmware sets for its built-in eSIM
PRODUCT_PACKAGES += OpenEUICC
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.telephony.euicc.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.euicc.xml
PRODUCT_VENDOR_PROPERTIES += \
    persist.radio.esim.slotswitch=tsds2 \
    ril.removableEsim1=0 \
    ril.removableEsim2=0

# LineageOS's own Updater app asks our list instead of theirs, and keeps the recovery in step (it must know our key)
PRODUCT_PRODUCT_PROPERTIES += lineage.updater.uri=@UPDATES@
PRODUCT_VENDOR_PROPERTIES += persist.vendor.recovery_update=true

# Public half of the spare update key: if the main keys are ever stolen, only this one can still reach every phone
ifneq ($(wildcard vendor/extra/spare.x509.pem),)
PRODUCT_EXTRA_OTA_KEYS += vendor/extra/spare
PRODUCT_EXTRA_RECOVERY_KEYS += vendor/extra/spare
endif
