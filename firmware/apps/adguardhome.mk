# SPDX-License-Identifier: GPL-2.0-only
# Retain the 25.12 package's unprivileged procd service and configuration.
include $(TOPDIR)/rules.mk

PKG_NAME:=adguardhome
PKG_VERSION:=1.0.2
PKG_RELEASE:=1

PKG_SOURCE:=AdGuardHome_linux_arm64-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://github.com/AdguardTeam/AdGuardHome/releases/download/v$(PKG_VERSION)/
PKG_SOURCE_URL_FILE:=AdGuardHome_linux_arm64.tar.gz
PKG_HASH:=811d8c8a0ef66cc2950b98b0becf62d2f065b0306d2d8b5fba4f60c763ea0835

PKG_LICENSE:=GPL-3.0-only
PKG_LICENSE_FILES:=AdGuardHome/LICENSE.txt
PKG_CPE_ID:=cpe:/a:adguard:adguardhome

include $(INCLUDE_DIR)/package.mk

define Package/adguardhome
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Network-wide ads and trackers blocking DNS server
  URL:=https://github.com/AdguardTeam/AdGuardHome
  DEPENDS:=@aarch64 +ca-bundle
  USERID:=adguardhome=853:adguardhome=853
endef

define Package/adguardhome/conffiles
/etc/adguardhome/adguardhome.yaml
/etc/config/adguardhome
endef

define Build/Prepare
	$(HOST_TAR) -xzf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/adguardhome/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/etc/capabilities $(1)/etc/config \
		$(1)/etc/init.d $(1)/etc/sysctl.d $(1)/etc/uci-defaults
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/AdGuardHome/AdGuardHome $(1)/usr/bin/AdGuardHome
	$(INSTALL_CONF) ./files/adguardhome.json $(1)/etc/capabilities/adguardhome.json
	$(INSTALL_CONF) ./files/adguardhome.conf $(1)/etc/config/adguardhome
	$(INSTALL_BIN) ./files/adguardhome.init $(1)/etc/init.d/adguardhome
	$(INSTALL_CONF) ./files/adguardhome.sysctl $(1)/etc/sysctl.d/50-adguardhome.conf
	$(INSTALL_BIN) ./files/adguardhome.defaults $(1)/etc/uci-defaults/adguardhome
endef

$(eval $(call BuildPackage,adguardhome))
