/** The "made by" credit shown in the top-right corner. Set a link to null to hide it. */
export const creator = {
  name: "Yosif",
  linkedinUrl: "https://www.linkedin.com/in/yosifwilliam/" as string | null,
};

/**
 * Each store's colour (inspired by its brand), so receipts are easy to tell apart when they
 * swap places. Used for the store name and the line along the top of its receipt.
 * A store not listed here stays plain white.
 */
export const storeColors: Record<string, string> = {
  almeera: "#2fb36d", // green
  carrefour: "#3d7fe6", // blue
  spar: "#e8413a", // red
  monoprix: "#f08a24", // orange
};
