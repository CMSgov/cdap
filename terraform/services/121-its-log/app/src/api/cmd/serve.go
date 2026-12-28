package cmd

import (
	"fmt"
	"log"
	"math/rand/v2"
	"os"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/endpoints"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/base"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/spf13/cobra"
	"github.com/spf13/viper"
	"go.uber.org/zap"
)

// theCommand represents the serve command
var theCommand = &cobra.Command{
	Use:   "serve",
	Short: "Serve the its-log API",
	Long: `Serve the its-log API
This takes no parameters; all configuration is provided
via the application's 'config.yaml'.
`,
	Run: serveCmd,
}

func serveCmd(cmd *cobra.Command, args []string) {

	// This will panic if we don't have the tools we need.
	err := base.ConfirmEnvVars()
	if err != nil {
		log.Println(err.Error())
		os.Exit(-1)
	}

	defer base.ConfigureLoggers(viper.GetString(constants.VIPER_ZAPMODE)).Sync()

	// Load the API keys from the environment
	err = base.GetApiKeys()
	zap.L().Debug("found API keys", zap.Int("length", len(base.LiveKeys)))
	if err != nil {
		zap.L().Error(err.Error())
		os.Exit(-2)
	}

	zap.L().Info("storage path", zap.String(constants.VIPER_STORAGE_PATH, viper.GetString(constants.VIPER_STORAGE_PATH)))
	zap.L().Info("archive path", zap.String(constants.VIPER_ARCHIVE_PATH, viper.GetString(constants.VIPER_ARCHIVE_PATH)))
	zap.L().Info("export path", zap.String(constants.VIPER_EXPORT_PATH, viper.GetString(constants.VIPER_EXPORT_PATH)))
	// Randomize the instance if we are debugging, and it is the right shape.
	// If there is no instance ID, we need to grab it from the env.
	// This has a particular shape in Fargate.
	if len(viper.GetString(constants.VIPER_INSTANCE_ID)) > 0 {
		// Leave it.
	} else if viper.GetString(constants.VIPER_GINMODE) == "debug" {
		id := fmt.Sprintf("DEBUG-INSTANCE-%d", rand.IntN(64))
		viper.Set(constants.VIPER_INSTANCE_ID, id)
	} else {
		if len(os.Getenv("ECS_CONTAINER_METADATA_URI_V4")) > 0 {
			// We will want to update this to grab instance information from the container host
			// This requires its own ticket. Adding to backlog for now.
			// curl -s "${ECS_CONTAINER_METADATA_URI_V4}/task" | jq -r '.TaskARN' | awk -F/ '{print $NF}'
			viper.Set(constants.VIPER_INSTANCE_ID, fmt.Sprintf("%s-%d",
				"aws-instance-", rand.IntN(64)))
		} else {
			// We're local
			viper.Set(constants.VIPER_INSTANCE_ID, fmt.Sprintf("%s-%d",
				os.Getenv("HOSTNAME"), rand.IntN(64)))
		}
	}
	zap.L().Info("instance id", zap.String(constants.VIPER_INSTANCE_ID, viper.GetString(constants.VIPER_INSTANCE_ID)))

	// Add OS signal handling; backlog.
	endpoints.Serve(types.ServeParams{
		Mode: viper.GetString(constants.VIPER_GINMODE),
	})

}

func init() {
	rootCmd.AddCommand(theCommand)
}
