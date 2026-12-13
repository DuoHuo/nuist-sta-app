import 'package:flutter/material.dart';

import 'pu_controller.dart';
import 'pu_models.dart';
import '../../core/ui/app_bottom_sheet.dart';

/// 展示 PU 活动详情。
Future<void> showPuActivityDetails(
  BuildContext context,
  PuSession session,
  PuActivity row,
) async {
  final request = row.id == null
      ? null
      : PuController.instance.client.queries(session).activityDetail(row.id!);
  await showAppModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    scrollControlDisabledMaxHeightRatio: 0.5,
    builder: (sheet) => FutureBuilder<PuActivity>(
      future: request,
      builder: (_, snapshot) {
        final d = snapshot.data;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text(
                row.name ?? '活动详情',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator(),
              if (snapshot.hasError) const Text('详情加载失败，重新打开可重试'),
              for (final field in [
                (
                  '报名时间',
                  '${d?.joinStartTime ?? row.joinStartTime ?? "待定"} ～ ${d?.joinEndTime ?? row.joinEndTime ?? "待定"}',
                ),
                (
                  '活动时间',
                  '${d?.startTime ?? row.startTime ?? "待定"} ～ ${d?.endTime ?? row.endTime ?? "待定"}',
                ),
                ('活动地点', d?.address ?? row.address),
                ('活动简介', d?.description ?? row.description),
                ('负责人', d?.contact ?? row.contact),
                ('负责人联系方式', d?.phone ?? row.phone),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(field.$1),
                  subtitle: SelectableText(
                    (field.$2 ?? '').trim().isEmpty ? '暂无信息' : field.$2!,
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
