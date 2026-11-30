json.payload do
  json.array! @catalogs do |catalog|
    json.partial! 'api/v1/accounts/catalogs/catalog', catalog: catalog
  end
end
