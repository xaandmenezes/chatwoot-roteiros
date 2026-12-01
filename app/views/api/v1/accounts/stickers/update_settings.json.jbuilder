json.payload do
  json.pack_name Current.account.sticker_pack_name.presence || Sticker::DEFAULT_PACK_NAME
  json.pack_publisher Current.account.sticker_pack_publisher.presence || Sticker::DEFAULT_PACK_PUBLISHER
end
