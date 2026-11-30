export const MAX_PDF_BYTES = 30 * 1024 * 1024;

const PDF_MIME_TYPE = 'application/pdf';

// Returns an i18n error key suffix, or an empty string when the file is valid.
export const validatePdfFile = file => {
  if (!file) return 'required';

  const isPdf =
    file.type === PDF_MIME_TYPE || file.name?.toLowerCase().endsWith('.pdf');

  if (!isPdf) return 'invalidType';
  if (file.size > MAX_PDF_BYTES) return 'tooLarge';

  return '';
};

export { formatUpdatedAt } from 'dashboard/components/widgets/conversation/Catalogs/helpers';
