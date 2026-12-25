#!/usr/bin/env python3
import sys
import os
import glob

def find_file(target_dir, filename, subdirs=None):
    """Finds a file in target_dir or in one of the subdirs."""
    if os.path.exists(os.path.join(target_dir, filename)):
        return os.path.join(target_dir, filename)
    if subdirs:
        for sd in subdirs:
            path = os.path.join(target_dir, sd, filename)
            if os.path.exists(path):
                return path
    return None

def patch_file(filepath):
    print(f"Patching {filepath}...")
    with open(filepath, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()

    # Normalize line endings to LF
    content = content.replace('\r\n', '\n')

    # Patch 1: set_wiphy_params (idempotent)
    target1 = "static int cfg80211_rtw_set_wiphy_params(struct wiphy *wiphy, u32 changed)"
    replacement1 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0))
static int cfg80211_rtw_set_wiphy_params(struct wiphy *wiphy, int changed_param, u32 changed)
#else
static int cfg80211_rtw_set_wiphy_params(struct wiphy *wiphy, u32 changed)
#endif"""
    if target1 in content and "cfg80211_rtw_set_wiphy_params(struct wiphy *wiphy, int changed_param" not in content:
        content = content.replace(target1, replacement1)
        print("  - Applied set_wiphy_params patch")

    # Patch 2: set_txpower
    target2 = """static int cfg80211_rtw_set_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 36)) || defined(COMPAT_KERNEL_RELEASE)
	enum nl80211_tx_power_setting type, int mbm)"""

    replacement2 = """static int cfg80211_rtw_set_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0))
	int link_id,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 36)) || defined(COMPAT_KERNEL_RELEASE)
	enum nl80211_tx_power_setting type, int mbm)"""

    if target2 in content:
        content = content.replace(target2, replacement2)
        print("  - Applied set_txpower patch")
    else:
        target2_var = target2.replace('\t', '    ')
        if target2_var in content:
            content = content.replace(target2_var, replacement2)
            print("  - Applied set_txpower patch (spaces variant)")

    # Patch 3: get_txpower (supporting both versions of the body)
    target3_original = """static int cfg80211_rtw_get_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
	int *dbm)
{
	_adapter *padapter = wiphy_to_adapter(wiphy);

	*dbm = padapter->mppriv.txpoweridx;

	return 0;
}"""

    replacement3_original = """static int cfg80211_rtw_get_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0))
	int link_id, unsigned int type,
#endif
	int *dbm)
{
	_adapter *padapter = wiphy_to_adapter(wiphy);

	*dbm = padapter->mppriv.txpoweridx;

	return 0;
}"""

    target3_other = """static int cfg80211_rtw_get_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
	int *dbm)
{
	_adapter *padapter = wiphy_to_adapter(wiphy);
	HAL_DATA_TYPE *pHalData = GET_HAL_DATA(padapter);

	RTW_INFO("%s\\n", __func__);

	// *dbm = (12);
	*dbm = pHalData->CurrentTxPwrIdx;

	return 0;
}"""

    replacement3_other = """static int cfg80211_rtw_get_txpower(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct wireless_dev *wdev,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0))
	int link_id, unsigned int type,
#endif
	int *dbm)
{
	_adapter *padapter = wiphy_to_adapter(wiphy);
	HAL_DATA_TYPE *pHalData = GET_HAL_DATA(padapter);

	RTW_INFO("%s\\n", __func__);

	// *dbm = (12);
	*dbm = pHalData->CurrentTxPwrIdx;

	return 0;
}"""

    if target3_original in content:
        content = content.replace(target3_original, replacement3_original)
        print("  - Applied get_txpower patch (original variant)")
    elif target3_original.replace('\t', '    ') in content:
        content = content.replace(target3_original.replace('\t', '    '), replacement3_original)
        print("  - Applied get_txpower patch (original spaces variant)")
    elif target3_other in content:
        content = content.replace(target3_other, replacement3_other)
        print("  - Applied get_txpower patch (other variant)")
    elif target3_other.replace('\t', '    ') in content:
        content = content.replace(target3_other.replace('\t', '    '), replacement3_other)
        print("  - Applied get_txpower patch (other spaces variant)")

    # Patch 4: set_monitor_channel
    target4 = """static int cfg80211_rtw_set_monitor_channel(struct wiphy *wiphy
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	, struct cfg80211_chan_def *chandef
#else
	, struct ieee80211_channel *chan
	, enum nl80211_channel_type channel_type
#endif
)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct ieee80211_channel *chan = chandef->chan;
#endif"""

    replacement4 = """static int cfg80211_rtw_set_monitor_channel(struct wiphy *wiphy
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 3, 0))
	, struct net_device *ndev
	, struct cfg80211_chan_def *chandef
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	, struct cfg80211_chan_def *chandef
#else
	, struct ieee80211_channel *chan
	, enum nl80211_channel_type channel_type
#endif
)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 3, 0))
	struct ieee80211_channel *chan = chandef->chan;
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(3, 8, 0))
	struct ieee80211_channel *chan = chandef->chan;
#endif"""

    if target4 in content:
        content = content.replace(target4, replacement4)
        print("  - Applied set_monitor_channel patch")
    else:
        target4_var = target4.replace('\t', '    ')
        if target4_var in content:
            content = content.replace(target4_var, replacement4)
            print("  - Applied set_monitor_channel patch (spaces variant)")

    # Patch 5: Linux 7.0+ cfg80211_ops net_device -> wireless_dev and cookie value changes
    if "KERNEL_VERSION(7, 0, 0)" not in content:
        # 5a. cfg80211_new_sta & cfg80211_del_sta
        old_new_sta = "\t\tcfg80211_new_sta(ndev, get_addr2_ptr(pmgmt_frame), &sinfo, GFP_ATOMIC);"
        new_new_sta = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\t\tcfg80211_new_sta(pwdev, get_addr2_ptr(pmgmt_frame), &sinfo, GFP_ATOMIC);
#else
\t\tcfg80211_new_sta(ndev, get_addr2_ptr(pmgmt_frame), &sinfo, GFP_ATOMIC);
#endif"""
        if old_new_sta in content:
            content = content.replace(old_new_sta, new_new_sta)

        old_del_sta = "\tcfg80211_del_sta(ndev, da, GFP_ATOMIC);"
        new_del_sta = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tcfg80211_del_sta(wdev, da, GFP_ATOMIC);
#else
\tcfg80211_del_sta(ndev, da, GFP_ATOMIC);
#endif"""
        if old_del_sta in content:
            content = content.replace(old_del_sta, new_del_sta)

        # 5b. add_key
        old_add_key = """static int cfg80211_rtw_add_key(struct wiphy *wiphy, struct net_device *ndev
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t, int link_id
#endif
\t, u8 key_index
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, struct key_params *params)
{"""
        new_add_key = """static int cfg80211_rtw_add_key(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev
#else
\tstruct net_device *ndev
#endif
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t, int link_id
#endif
\t, u8 key_index
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, struct key_params *params)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_add_key in content:
            content = content.replace(old_add_key, new_add_key)

        # 5c. get_key
        old_get_key = """static int cfg80211_rtw_get_key(struct wiphy *wiphy, struct net_device *ndev
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t, int link_id
#endif
\t, u8 keyid
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, void *cookie
\t, void (*callback)(void *cookie, struct key_params *))
{"""
        new_get_key = """static int cfg80211_rtw_get_key(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev
#else
\tstruct net_device *ndev
#endif
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t, int link_id
#endif
\t, u8 keyid
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, void *cookie
\t, void (*callback)(void *cookie, struct key_params *))
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_get_key in content:
            content = content.replace(old_get_key, new_get_key)

        # 5d. del_key
        old_del_key = """static int cfg80211_rtw_del_key(struct wiphy *wiphy, struct net_device *ndev,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t\t\t\tint link_id,
#endif
\t\t\t\tu8 key_index, bool pairwise, const u8 *mac_addr)
#else\t/* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
\t\t\t\tu8 key_index, const u8 *mac_addr)
#endif /* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
{"""
        new_del_key = """static int cfg80211_rtw_del_key(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\t\t\t\tstruct wireless_dev *wdev,
#else
\t\t\t\tstruct net_device *ndev,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t\t\t\tint link_id,
#endif
\t\t\t\tu8 key_index, bool pairwise, const u8 *mac_addr)
#else\t/* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
\t\t\t\tu8 key_index, const u8 *mac_addr)
#endif /* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_del_key in content:
            content = content.replace(old_del_key, new_del_key)

        # 5e. get_station
        old_get_sta = """static int cfg80211_rtw_get_station(struct wiphy *wiphy,
\tstruct net_device *ndev,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_info *sinfo)
{"""
        new_get_sta = """static int cfg80211_rtw_get_station(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev,
#else
\tstruct net_device *ndev,
#endif
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_info *sinfo)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_get_sta in content:
            content = content.replace(old_get_sta, new_get_sta)

        # 5f. add_station
        old_add_sta = """static int\tcfg80211_rtw_add_station(struct wiphy *wiphy, struct net_device *ndev,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_parameters *params)
{"""
        new_add_sta = """static int\tcfg80211_rtw_add_station(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev,
#else
\tstruct net_device *ndev,
#endif
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_parameters *params)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_add_sta in content:
            content = content.replace(old_add_sta, new_add_sta)

        # 5g. del_station
        old_del_sta_cb = """static int\tcfg80211_rtw_del_station(struct wiphy *wiphy, struct net_device *ndev,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac
#elif (LINUX_VERSION_CODE < KERNEL_VERSION(3, 19, 0))
\tconst u8 *mac
#else
\tstruct station_del_parameters *params
#endif
)
{"""
        new_del_sta_cb = """static int\tcfg80211_rtw_del_station(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev,
#else
\tstruct net_device *ndev,
#endif
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac
#elif (LINUX_VERSION_CODE < KERNEL_VERSION(3, 19, 0))
\tconst u8 *mac
#else
\tstruct station_del_parameters *params
#endif
)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_del_sta_cb in content:
            content = content.replace(old_del_sta_cb, new_del_sta_cb)

        # 5h. change_station
        old_chg_sta = """static int\tcfg80211_rtw_change_station(struct wiphy *wiphy, struct net_device *ndev,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_parameters *params)
{"""
        new_chg_sta = """static int\tcfg80211_rtw_change_station(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct wireless_dev *wdev,
#else
\tstruct net_device *ndev,
#endif
#if (LINUX_VERSION_CODE < KERNEL_VERSION(3, 16, 0))
\tu8 *mac,
#else
\tconst u8 *mac,
#endif
\tstruct station_parameters *params)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        if old_chg_sta in content:
            content = content.replace(old_chg_sta, new_chg_sta)

        # 5i. dump_station
        old_dump_sta = """static int\tcfg80211_rtw_dump_station(struct wiphy *wiphy, struct net_device *ndev,
\t\tint idx, u8 *mac, struct station_info *sinfo)
{"""
        new_dump_sta = """static int\tcfg80211_rtw_dump_station(struct wiphy *wiphy,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\t\tstruct wireless_dev *wdev,
#else
\t\tstruct net_device *ndev,
#endif
\t\tint idx, u8 *mac, struct station_info *sinfo)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -ENOENT;
#endif"""
        if old_dump_sta in content:
            content = content.replace(old_dump_sta, new_dump_sta)

        # 5j. remain_on_channel cookie + rx_addr
        old_roch_sig = "\tunsigned int duration, u64 *cookie)"
        new_roch_sig = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tunsigned int duration, u64 cookie, const u8 *rx_addr)
#else
\tunsigned int duration, u64 *cookie)
#endif"""
        if old_roch_sig in content:
            content = content.replace(old_roch_sig, new_roch_sig)

        old_roch_body = """\t*cookie = ATOMIC_INC_RETURN(&pcfg80211_wdinfo->ro_ch_cookie_gen);

\tRTW_INFO(FUNC_ADPT_FMT"%s ch:%u duration:%d, cookie:0x%llx\\n"
\t\t, FUNC_ADPT_ARG(padapter), wdev == wiphy_to_pd_wdev(wiphy) ? " PD" : ""
\t\t, remain_ch, duration, *cookie);"""
        new_roch_body = """#if (LINUX_VERSION_CODE < KERNEL_VERSION(7, 0, 0))
\t*cookie = ATOMIC_INC_RETURN(&pcfg80211_wdinfo->ro_ch_cookie_gen);
#define rtw_roch_cookie (*cookie)
#else
#define rtw_roch_cookie cookie
#endif

\tRTW_INFO(FUNC_ADPT_FMT"%s ch:%u duration:%d, cookie:0x%llx\\n"
\t\t, FUNC_ADPT_ARG(padapter), wdev == wiphy_to_pd_wdev(wiphy) ? " PD" : ""
\t\t, remain_ch, duration, rtw_roch_cookie);"""
        if old_roch_body in content:
            content = content.replace(old_roch_body, new_roch_body)
            content = content.replace("pcfg80211_wdinfo->remain_on_ch_cookie = *cookie;", "pcfg80211_wdinfo->remain_on_ch_cookie = rtw_roch_cookie;")
            content = content.replace("rtw_cfg80211_ready_on_channel(wdev, *cookie, channel, channel_type, duration, GFP_KERNEL);", "rtw_cfg80211_ready_on_channel(wdev, rtw_roch_cookie, channel, channel_type, duration, GFP_KERNEL);\n#undef rtw_roch_cookie")

        # 5k. mgmt_tx cookie
        old_mgmt_sig = """#else
\tstruct cfg80211_mgmt_tx_params *params,
#endif
\tu64 *cookie)"""
        new_mgmt_sig = """#else
\tstruct cfg80211_mgmt_tx_params *params,
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tu64 cookie)
#else
\tu64 *cookie)
#endif"""
        if old_mgmt_sig in content:
            content = content.replace(old_mgmt_sig, new_mgmt_sig)

        old_mgmt_cookie = """\t/* cookie generation */
\t*cookie = (unsigned long) buf;"""
        new_mgmt_cookie = """#if (LINUX_VERSION_CODE < KERNEL_VERSION(7, 0, 0))
\t/* cookie generation */
\t*cookie = (unsigned long) buf;
#define rtw_mgmt_cookie (*cookie)
#else
#define rtw_mgmt_cookie cookie
#endif"""
        if old_mgmt_cookie in content:
            content = content.replace(old_mgmt_cookie, new_mgmt_cookie)
            content = content.replace("rtw_cfg80211_mgmt_tx_status(wdev, *cookie, buf, len, ack, GFP_KERNEL);", "rtw_cfg80211_mgmt_tx_status(wdev, rtw_mgmt_cookie, buf, len, ack, GFP_KERNEL);")
            content = content.replace("cfg80211_action_tx_status(ndev, *cookie, buf, len, ack, GFP_KERNEL);", "cfg80211_action_tx_status(ndev, rtw_mgmt_cookie, buf, len, ack, GFP_KERNEL);\n#undef rtw_mgmt_cookie")

        print("  - Applied Linux 7.0+ cfg80211_ops compatibility patches")

    # Patch 6: Linux 7.4+ cfg80211_ops key callbacks (bool pairwise -> enum nl80211_key_type key_type)
    if "enum nl80211_key_type key_type" not in content:
        old_add_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, struct key_params *params)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        new_add_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\t, enum nl80211_key_type key_type
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, struct key_params *params)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\tbool pairwise = (key_type == NL80211_KEYTYPE_PAIRWISE);
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""

        old_get_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, void *cookie
\t, void (*callback)(void *cookie, struct key_params *))
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        new_get_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\t, enum nl80211_key_type key_type
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
\t, bool pairwise
#endif
\t, const u8 *mac_addr, void *cookie
\t, void (*callback)(void *cookie, struct key_params *))
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\tbool pairwise = (key_type == NL80211_KEYTYPE_PAIRWISE);
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""

        old_del_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t\t\t\tint link_id,
#endif
\t\t\t\tu8 key_index, bool pairwise, const u8 *mac_addr)
#else\t/* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
\t\t\t\tu8 key_index, const u8 *mac_addr)
#endif /* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""
        new_del_74 = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\t\t\t\tint link_id,
\t\t\t\tu8 key_index, enum nl80211_key_type key_type, const u8 *mac_addr)
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) || defined(COMPAT_KERNEL_RELEASE)
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
\t\t\t\tint link_id,
#endif
\t\t\t\tu8 key_index, bool pairwise, const u8 *mac_addr)
#else\t/* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
\t\t\t\tu8 key_index, const u8 *mac_addr)
#endif /* (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 37)) */
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\tbool pairwise = (key_type == NL80211_KEYTYPE_PAIRWISE);
#endif
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0))
\tstruct net_device *ndev = wdev ? wdev_to_ndev(wdev) : NULL;
\tif (!ndev) return -EINVAL;
#endif"""

        applied_74 = False
        if old_add_74 in content:
            content = content.replace(old_add_74, new_add_74, 1)
            applied_74 = True
        if old_get_74 in content:
            content = content.replace(old_get_74, new_get_74, 1)
            applied_74 = True
        if old_del_74 in content:
            content = content.replace(old_del_74, new_del_74, 1)
            applied_74 = True
        if applied_74:
            print("  - Applied Linux 7.4+ nl80211_key_type compatibility patches")

    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)
    print("Patching completed.")

def patch_makefile(makefile_path):
    print(f"Patching {makefile_path}...")
    with open(makefile_path, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()

    # Comment out old ccflags-y declarations at the top of the file to prevent recursion/looping
    old_ccflags_decl = """ccflags-y += $(EXTRA_CFLAGS)
ccflags-y += -I$(src) -isystem $(src) -Wno-quoted-include-in-angled-header -Wno-error=quoted-include-in-angled-header"""
    
    old_ccflags_decl_alt = """ccflags-y += $(EXTRA_CFLAGS)
ccflags-y += -I$(src) -isystem $(src)"""
    
    if old_ccflags_decl in content:
        commented = "\n".join(["# " + line for line in old_ccflags_decl.splitlines()])
        content = content.replace(old_ccflags_decl, commented)
        print("  - Commented out ccflags-y at the top of Makefile")
    elif old_ccflags_decl_alt in content:
        commented = "\n".join(["# " + line for line in old_ccflags_decl_alt.splitlines()])
        content = content.replace(old_ccflags_decl_alt, commented)
        print("  - Commented out ccflags-y (alt) at the top of Makefile")

    # Add the clean, non-recursive ccflags-y definition right before SUBARCH := ...
    subarch_decl = "SUBARCH := $(shell uname -m"
    new_ccflags = """ccflags-y := $(EXTRA_CFLAGS)
ccflags-y += -I$(src) -isystem $(src) -Wno-quoted-include-in-angled-header -Wno-error=quoted-include-in-angled-header

SUBARCH := $(shell uname -m"""

    if subarch_decl in content and "ccflags-y :=" not in content:
        content = content.replace(subarch_decl, new_ccflags)
        print("  - Added clean ccflags-y evaluation before SUBARCH")

    with open(makefile_path, 'w', encoding='utf-8') as f:
        f.write(content)
    print("Makefile patching completed.")

def patch_headers(target_dir):
    # 1. Patch osdep_service_linux.h
    osdep_path = find_file(target_dir, "osdep_service_linux.h", ["include", "os_dep/linux"])
    if osdep_path:
        print(f"Patching {osdep_path}...")
        with open(osdep_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
        
        # Normalize line endings
        content = content.replace('\r\n', '\n')
        
        # Include timer.h and declare from_timer wrapper
        if "#include <linux/version.h>" in content and "undef del_timer_sync" not in content:
            # Remove any previous partial patch if it was applied
            content = content.replace("""#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)
#ifndef from_timer
#define from_timer timer_container_of
#endif
#endif""", "")
            # Remove the previous attempt at del_timer_sync patch if it exists
            content = content.replace("""#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 15, 0)
#ifndef del_timer_sync
#define del_timer_sync timer_delete_sync
#endif
#ifndef del_timer
#define del_timer timer_delete
#endif
#endif""", "")
            if "#include <linux/timer.h>" in content:
                content = content.replace("#include <linux/timer.h>\n", "")
                content = content.replace("#include <linux/timer.h>", "")
            
            replacement = """#include <linux/version.h>
#include <linux/timer.h>

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 15, 0)
#undef del_timer_sync
#define del_timer_sync timer_delete_sync
#undef del_timer
#define del_timer timer_delete
#endif

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)
#ifndef from_timer
#define from_timer timer_container_of
#endif
#endif

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 19, 0)
static inline char *rtw_compat_strncpy(char *dest, const char *src, size_t count)
{
	size_t i;
	for (i = 0; i < count && src[i] != '\0'; i++)
		dest[i] = src[i];
	for (; i < count; i++)
		dest[i] = '\0';
	return dest;
}
#ifndef strncpy
#define strncpy rtw_compat_strncpy
#endif
#endif"""
            content = content.replace("#include <linux/version.h>", replacement)
            print("  - Added timer/delete/strncpy compatibility patch to osdep_service_linux.h")
            with open(osdep_path, 'w', encoding='utf-8') as f:
                f.write(content)
        elif "rtw_compat_strncpy" not in content and "#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)" in content:
            anchor = """#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)
#ifndef from_timer
#define from_timer timer_container_of
#endif
#endif"""
            replacement = anchor + """

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 19, 0)
static inline char *rtw_compat_strncpy(char *dest, const char *src, size_t count)
{
	size_t i;
	for (i = 0; i < count && src[i] != '\0'; i++)
		dest[i] = src[i];
	for (; i < count; i++)
		dest[i] = '\0';
	return dest;
}
#ifndef strncpy
#define strncpy rtw_compat_strncpy
#endif
#endif"""
            content = content.replace(anchor, replacement)
            print("  - Added strncpy compatibility patch to osdep_service_linux.h")
            with open(osdep_path, 'w', encoding='utf-8') as f:
                f.write(content)

    # 2. Patch rtw_security.h to rename sha256_* functions
    security_path = find_file(target_dir, "rtw_security.h", ["include", "core"])
    if security_path:
        print(f"Patching {security_path}...")
        with open(security_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
            
        if "struct sha256_state_rtk" in content and "rtw_sha256_init" not in content:
            replacement = """#define sha256_init rtw_sha256_init
#define sha256_process rtw_sha256_process
#define sha256_done rtw_sha256_done
#define sha256_vector rtw_sha256_vector
#define sha256_compress rtw_sha256_compress
#define sha256_prf rtw_sha256_prf

struct sha256_state_rtk"""
            content = content.replace("struct sha256_state_rtk", replacement)
            print("  - Added sha256 rename macros to rtw_security.h")
            with open(security_path, 'w', encoding='utf-8') as f:
                f.write(content)

    # 3. Patch rtw_debug.h for RTW_LOG_LEVEL fallback when debug is disabled
    debug_path = find_file(target_dir, "rtw_debug.h", ["include", "core"])
    if debug_path:
        print(f"Patching {debug_path}...")
        with open(debug_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
            
        if "#ifdef CONFIG_RTW_DEBUG" in content and "RTW_LOG_LEVEL" not in content[:content.find("#ifdef CONFIG_RTW_DEBUG")]:
            replacement = """#ifndef CONFIG_RTW_DEBUG
#ifndef RTW_LOG_LEVEL
#define RTW_LOG_LEVEL 0
#endif
#ifndef rtw_drv_log_level
#define rtw_drv_log_level 0
#endif
#endif

#ifdef CONFIG_RTW_DEBUG"""
            content = content.replace("#ifdef CONFIG_RTW_DEBUG", replacement)
            print("  - Added debug level fallbacks to rtw_debug.h")
            with open(debug_path, 'w', encoding='utf-8') as f:
                f.write(content)

    # 4. Patch platform_aml_s905_sdio.h (if present)
    platform_path = find_file(target_dir, "platform_aml_s905_sdio.h", ["platform"])
    if platform_path:
        print(f"Patching {platform_path}...")
        with open(platform_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
        if '#include "version.h"' in content:
            content = content.replace('#include "version.h"', '#include <linux/version.h>')
            print("  - Replaced #include \"version.h\" with <linux/version.h> in platform header")
            with open(platform_path, 'w', encoding='utf-8') as f:
                f.write(content)

    # 5. Patch rtw_br_ext.c (pppoe_hdr.tag removed from kernel uapi headers in modern kernels)
    br_ext_path = find_file(target_dir, "rtw_br_ext.c", ["core"])
    if br_ext_path:
        print(f"Patching {br_ext_path}...")
        with open(br_ext_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
        if "(unsigned char *)ph->tag" in content:
            content = content.replace("(unsigned char *)ph->tag", "(unsigned char *)(ph + 1)")
            print("  - Replaced ph->tag with (ph + 1) in rtw_br_ext.c")
            with open(br_ext_path, 'w', encoding='utf-8') as f:
                f.write(content)

    # 6. Patch os_intfs.c (ndo_do_ioctl removed in Linux 7.4 -> use ndo_eth_ioctl)
    os_intfs_path = find_file(target_dir, "os_intfs.c", ["os_dep/linux"])
    if os_intfs_path:
        print(f"Patching {os_intfs_path}...")
        with open(os_intfs_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
        changed = False
        old_chk = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 29))
\tif (dev->netdev_ops == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_do_ioctl == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_do_ioctl != rtw_ioctl)"""
        new_chk = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\tif (dev->netdev_ops == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_eth_ioctl == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_eth_ioctl != rtw_ioctl)
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 29))
\tif (dev->netdev_ops == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_do_ioctl == NULL)
\t\treturn NOTIFY_DONE;

\tif (dev->netdev_ops->ndo_do_ioctl != rtw_ioctl)"""
        if old_chk in content and "dev->netdev_ops->ndo_eth_ioctl" not in content:
            content = content.replace(old_chk, new_chk, 1)
            changed = True
        old_op = "\t.ndo_do_ioctl = rtw_ioctl,"
        new_op = """#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0))
\t.ndo_eth_ioctl = rtw_ioctl,
#else
\t.ndo_do_ioctl = rtw_ioctl,
#endif"""
        if old_op in content and ".ndo_eth_ioctl = rtw_ioctl" not in content:
            content = content.replace(old_op, new_op, 1)
            changed = True
        if changed:
            print("  - Applied Linux 7.4+ ndo_eth_ioctl compatibility patch to os_intfs.c")
            with open(os_intfs_path, 'w', encoding='utf-8') as f:
                f.write(content)

def main():
    if len(sys.argv) > 1:
        target_dir = sys.argv[1]
    else:
        src_dirs = glob.glob('/usr/src/8188eu-*')
        if not src_dirs:
            print("No driver directory found in /usr/src/8188eu-*")
            sys.exit(1)
        target_dir = src_dirs[0]

    # Find ioctl_cfg80211.c
    file_to_patch = find_file(target_dir, "ioctl_cfg80211.c", ["os_dep/linux"])
    if not file_to_patch:
        print(f"File not found: ioctl_cfg80211.c in {target_dir}")
        sys.exit(1)

    patch_file(file_to_patch)

    # Find Makefile
    makefile_to_patch = os.path.join(target_dir, "Makefile")
    if os.path.exists(makefile_to_patch):
        patch_makefile(makefile_to_patch)

    # Patch headers
    patch_headers(target_dir)

if __name__ == "__main__":
    main()
