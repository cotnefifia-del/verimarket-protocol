.PHONY: deploy

# Deploy on Sepolia: 
deploy-sepolia:
	set -a; \
	. ./.env; \
	set +a; \
	forge script script/DeployVeriMarket.s.sol:DeployVeriMarket \
		--rpc-url "$$SEPOLIA_RPC_URL" \
		--account deployer_sepolia \
		--broadcast \
		--verify --etherscan-api-key "$$ETHERSCAN_API_KEY" --delay 20 --retries 100