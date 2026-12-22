#ifndef RUNNER_CLIENT_METADATA_CHANNEL_H_
#define RUNNER_CLIENT_METADATA_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <optional>

// 自有服务 Windows 客户端元数据通道；原始 MachineGuid 不离开原生层。
class ClientMetadataChannel {
 public:
  explicit ClientMetadataChannel(flutter::BinaryMessenger* messenger);
  ~ClientMetadataChannel();

  ClientMetadataChannel(const ClientMetadataChannel&) = delete;
  ClientMetadataChannel& operator=(const ClientMetadataChannel&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::optional<flutter::EncodableMap> cached_;
};

#endif  // RUNNER_CLIENT_METADATA_CHANNEL_H_
