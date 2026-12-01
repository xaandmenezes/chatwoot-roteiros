json.payload do
  json.array! @stickers do |sticker|
    json.partial! 'api/v1/accounts/stickers/sticker', sticker: sticker
  end
end

json.meta do
  json.pack_name Current.account.sticker_pack_name.presence || Sticker::DEFAULT_PACK_NAME
  json.pack_publisher Current.account.sticker_pack_publisher.presence || Sticker::DEFAULT_PACK_PUBLISHER
end
