include $(TOPDIR)/rules.mk

PKG_NAME:=tailscale
PKG_VERSION:=1.106.5
PKG_RELEASE:=1
PKG_LICENSE:=BSD-3-Clause

include $(INCLUDE_DIR)/package.mk

# The OpenWrt-UPX multicall executable must remain byte-identical.
RSTRIP:=:

define Package/tailscale
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=Tailscale (OpenWrt-UPX)
  URL:=https://tailscale.com
  DEPENDS:=@aarch64 +ca-bundle +kmod-tun
  PROVIDES:=tailscaled
endef

# luci-app-tailscale owns the service, helper and UCI defaults.
define Package/tailscale/conffiles
/etc/tailscale/
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

Build/Configure:=
Build/Compile:=

define Package/tailscale/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/tailscaled $(1)/usr/sbin/tailscaled
	(cd $(1)/usr/sbin && sha256sum -c $(CURDIR)/files/tailscaled.sha256)
	$(LN) tailscaled $(1)/usr/sbin/tailscale
endef

$(eval $(call BuildPackage,tailscale))
