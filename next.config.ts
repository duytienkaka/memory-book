import type { NextConfig } from "next";

const config: NextConfig = {
  output: "export",
  devIndicators: false,
  experimental: { agentFeedback: false },
};

export default config;

